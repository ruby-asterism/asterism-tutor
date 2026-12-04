require_relative "test_helper"
require "fileutils"

# "make" and "fix" on a document: the LLM writes only the changes (<edit>
# blocks), the gem puts them into the document the device sent, and the
# device gets the whole document as before. Edits.apply on its own, then the
# flow through the helper with the fake LLM (no router).
class TestEdits < Minitest::Test
  TMP = Dir.mktmpdir("asterism-tutor-edits")
  Minitest.after_run { FileUtils.rm_rf(TMP) }
  E = Tutor::Edits

  DOC = <<~RUBY.freeze
    class Counter < FmrbApp
      def on_create
        @n = 0
      end

      def on_update
        100
      end
    end
  RUBY

  def edit(old, new) = { "old" => old, "new" => new }

  # --- Edits.apply ---

  def test_parse_reads_old_and_new_lines
    t = "<explain>x</explain>\n<edit>\n<old>\n    @n = 0\n</old>\n<new>\n    @n = 0\n    @step = 1\n</new>\n</edit>\n" \
        "<edit><old>\n  def on_update\n</old><new>\n</new></edit>"
    es = E.parse(t)
    assert_equal [edit(["    @n = 0"], ["    @n = 0", "    @step = 1"]), edit(["  def on_update"], [])], es
    assert_equal es, Tutor::Prompt.parse(t)["edits"]
  end

  def test_apply_several_edits_against_the_document_as_sent
    out = E.apply(DOC, [edit(["    @n = 0"], ["    @n = 0", "    @step = 1"]),
                        edit(["  def on_update", "    100"], ["  def on_update", "    50"])])
    assert_empty out["failures"]
    assert_equal DOC.sub("    @n = 0\n", "    @n = 0\n    @step = 1\n").sub("    100\n", "    50\n"), out["doc"]
  end

  def test_not_found_many_and_overlap_fail_the_whole_answer
    out = E.apply(DOC, [edit(["  def on_draw"], ["x"]), edit(["  end"], ["x"])])
    assert_nil out["doc"]
    assert_equal [%w[not_found], %w[many]], out["failures"].map { [_1["why"]] }
    assert_equal 2, out["failures"][1]["count"]
    over = E.apply(DOC, [edit(["  def on_create", "    @n = 0"], ["a"]), edit(["    @n = 0", "  end", ""], ["b"])])
    assert_equal ["overlap"], over["failures"].map { _1["why"] }
    assert_equal ["form"], E.apply(DOC, [edit(nil, ["x"])])["failures"].map { _1["why"] }
    assert_equal ["empty"], E.apply(DOC, [edit([""], ["x"])])["failures"].map { _1["why"] }
  end

  def test_trailing_whitespace_and_crlf_do_not_count
    out = E.apply(DOC, [edit(["    @n = 0   "], ["    @n = 1"])])
    assert_equal DOC.sub("@n = 0", "@n = 1"), out["doc"]
    crlf = DOC.gsub("\n", "\r\n")
    out = E.apply(crlf, E.parse("<edit><old>\r\n    @n = 0\r\n</old><new>\r\n    @n = 1\r\n    @m = 2\r\n</new></edit>"))
    assert_equal crlf.sub("@n = 0\r\n", "@n = 1\r\n    @m = 2\r\n"), out["doc"]
    # leading whitespace counts: a different indent is a different line
    assert_equal ["not_found"], E.apply(DOC, [edit(["@n = 0"], ["@n = 1"])])["failures"].map { _1["why"] }
  end

  def test_line_numbers_copied_from_the_prompt_are_read_without_them
    out = E.apply(DOC, [edit(["3|     @n = 0"], ["3|     @n = 5"])])
    assert_equal DOC.sub("@n = 0", "@n = 5"), out["doc"]
    assert_equal 1, out["numbered"]
  end

  def test_delete_and_a_last_line_without_newline
    out = E.apply(DOC, [edit(["", "  def on_update", "    100", "  end"], [])])
    assert_equal "class Counter < FmrbApp\n  def on_create\n    @n = 0\n  end\nend\n", out["doc"]
    out = E.apply("a = 1\nb = 2", [edit(["b = 2"], ["b = 3", "c = 4"])])
    assert_equal "a = 1\nb = 3\nc = 4", out["doc"]
  end

  # --- the flow ---

  def setup
    work = Dir.mktmpdir(nil, TMP)
    over = { "store" => { "log_dir" => File.join(work, "log"), "state_dir" => File.join(work, "state") },
             "sources" => { "enabled" => false } }
    @cfg = Tutor::Config.load(nil, Tutor::Config.deep_merge(over, @over || {}), env: {})
    @llm = Tutor::LLM::Fake.new
    @srv = Tutor::Server.new(@cfg, llm: @llm)
  end

  def teardown
    @srv&.jobs&.stop
  end

  def restart(over)
    teardown
    @over = over
    setup
  end

  def run_req(text, mode: "make", doc: nil)
    req = { "mode" => mode, "text" => text, "fw" => "3.1.0" }
    req.merge!(send_doc(doc)) if doc
    id = @srv.helper.ask(req, from: "d1")["ticket"]
    assert id
    t0 = Time.now
    sleep 0.05 until %w[done failed].include?(@srv.store.ticket(id)["state"]) || Time.now - t0 > 20
    [id, @srv.helper.result(id, from: "d1")]
  end

  # Inline when it fits the piece hello gives, else in pieces (as the device).
  def send_doc(doc)
    h = @srv.helper
    return { "doc_text" => doc } if doc.bytesize <= h.piece_max
    id = h.doc_begin(doc.bytesize, from: "d1")["doc"]
    pieces = []
    doc.each_line { |l| pieces.empty? || pieces.last.bytesize + l.bytesize > h.piece_max ? pieces << l.dup : pieces.last << l }
    pieces.each_with_index { |p, i| assert h.doc_piece(id, i, p, from: "d1")["have"] }
    { "doc" => id }
  end

  def recs(id, ev) = @srv.log.records.select { _1["ticket"] == id && _1["ev"] == ev }
  def prompt_of(n) = @llm.seen[n][:messages].last[:content].to_s
  def device_doc(id, r) = (0...r["pieces"]).map { @srv.helper.result_piece(id, _1, from: "d1")["text"] }.join

  # An app of about 6 KB, its "#---fmrb" comment on top.
  def big_app
    body = (1..105).map { "  def step#{_1}\n    @v#{_1} = #{_1} * 2 # keep the value #{_1}\n  end\n\n" }.join
    "#{Tutor::LLM::Fake::META}class Big < FmrbApp\n  def on_create\n    @n = 0\n  end\n\n#{body}end\n"
  end

  def test_small_request_on_a_6kb_document_is_a_small_answer_and_the_whole_document
    doc = big_app
    assert_operator doc.bytesize, :>, 6000
    id, r = run_req("ボタンの色を変えて", doc: doc)
    assert_equal "doc", r["kind"], r.inspect
    want = doc.sub("class Big < FmrbApp\n", "# AI: Changed as asked.\nclass Big < FmrbApp\n")
    assert_equal want, device_doc(id, r)
    assert_equal want.bytesize, r["doc_bytes"]
    llm = recs(id, "llm")
    assert_equal 1, llm.size
    assert_operator llm[0]["answer"].bytesize, :<, 300
    assert_equal "edits", llm[0]["form"]
    assert_includes llm[0]["prompt"], Tutor::Prompt::EDIT_HEAD
    used = recs(id, "result")[0]["used"]
    assert_equal ["edits", 1, 0, false], used.values_at("form", "edits", "edit_fails", "fallback")
    assert_equal "edits", recs(id, "check")[0]["answer_form"]
  end

  def test_fix_on_a_document_uses_edits_and_keeps_the_meta
    doc = big_app
    id, r = run_req("動かない", mode: "fix", doc: doc)
    assert_equal "doc", r["kind"], r.inspect
    assert_includes r["explain"], "直しました"
    assert device_doc(id, r).start_with?(Tutor::LLM::Fake::META)
    assert_equal "edits", recs(id, "llm")[0]["form"]
  end

  def test_an_edit_that_does_not_fit_is_asked_again_quoting_it
    id, r = run_req("[[edit_miss]] 数を 2 ずつ増やして", doc: DOC)
    assert_equal "doc", r["kind"], r.inspect
    assert_equal 2, @llm.seen.size
    again = prompt_of(1)
    assert_includes again, "今の文書に入れられない"
    assert_includes again, "    this line is not in the document"
    assert_includes again, "<child>\n[[edit_miss]] 数を 2 ずつ増やして\n</child>"
    assert_includes again, Tutor::Prompt::EDIT_HEAD
    assert(@llm.seen[1][:messages].none? { _1[:role] == "assistant" })
    checks = recs(id, "check")
    assert_equal [false, true], checks.map { _1["ok"] }
    assert_equal "not_found", checks[0]["edit_failures"][0]["why"]
    assert_equal ["edits"], recs(id, "retry").map { _1["why"] }
    used = recs(id, "result")[0]["used"]
    assert_equal [1, false], used.values_at("edit_fails", "fallback")
  end

  def test_an_old_text_found_many_times_is_told_how_many
    _id, r = run_req("[[edit_many]] 直して", mode: "fix", doc: DOC)
    assert_equal "doc", r["kind"], r.inspect
    assert_includes prompt_of(1), "2 か所に当たる"
  end

  def test_edits_that_never_fit_fall_back_to_the_whole_document
    id, r = run_req("[[edit_miss_always]] 作って", doc: DOC)
    assert_equal "doc", r["kind"], r.inspect
    assert_equal %w[edits edits code], recs(id, "llm").map { _1["form"] }
    assert_includes prompt_of(2), Tutor::Prompt::WHOLE_RULE
    assert_includes prompt_of(2), Tutor::Prompt::MODE_TEXT["make"]
    refute_includes prompt_of(2), Tutor::Prompt::EDIT_HEAD
    assert_equal Tutor::LLM::Fake::APP, recs(id, "result")[0]["doc"]
    used = recs(id, "result")[0]["used"]
    assert_equal ["code", 2, true], used.values_at("form", "edit_fails", "fallback")
    assert_equal 1, recs(id, "edits_fallback").size
  end

  def test_the_fallback_gets_an_answer_even_without_retries
    restart("limits" => { "retries" => 0 })
    id, r = run_req("[[edit_miss_always]] 作って", doc: DOC)
    assert_equal "doc", r["kind"], r.inspect
    assert_equal %w[edits code], recs(id, "llm").map { _1["form"] }
  end

  def test_numbered_old_lines_and_a_whole_document_are_taken
    id, r = run_req("[[numbered]] 直して", mode: "fix", doc: DOC)
    assert_equal "doc", r["kind"], r.inspect
    assert_equal 1, @llm.seen.size
    assert_equal 1, recs(id, "check")[0]["numbered"]
    assert_equal "# AI: Changed as asked.\n#{DOC}", recs(id, "result")[0]["doc"]
    id, r = run_req("[[whole]] 全部作り直して", doc: DOC)
    assert_equal "doc", r["kind"], r.inspect
    assert_equal "code", recs(id, "check")[0]["answer_form"]
    assert_equal Tutor::LLM::Fake::APP, recs(id, "result")[0]["doc"]
  end

  def test_checks_run_on_the_document_with_the_edits_in
    id, r = run_req("[[regexp]] 作って", doc: DOC)
    assert_equal "doc", r["kind"], r.inspect
    checks = recs(id, "check")
    assert_equal [false, true], checks.map { _1["ok"] }
    assert_equal "regexp_literal", checks[0]["problems"][0]["id"]
    assert_includes prompt_of(1), "`PAT = \"a\" =~ /a/`"
    refute_includes recs(id, "result")[0]["doc"], "=~"
  end

  def test_a_new_app_hint_and_ask_are_not_edits
    [["make", nil], ["make", " \n"], ["hint", DOC], ["ask", nil]].each_with_index do |(mode, doc), i|
      run_req("ふつうの頼み", mode: mode, doc: doc)
      refute_includes prompt_of(i), Tutor::Prompt::EDIT_HEAD, "#{mode} #{doc.inspect}"
    end
  end

  def test_edits_can_be_turned_off
    restart("edits" => { "enabled" => false })
    id, r = run_req("直して", mode: "fix", doc: DOC)
    assert_equal "doc", r["kind"], r.inspect
    refute_includes prompt_of(0), Tutor::Prompt::EDIT_HEAD
    assert_equal "code", recs(id, "llm")[0]["form"]
  end
end
