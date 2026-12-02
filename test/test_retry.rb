require_relative "test_helper"
require "fileutils"

# Answers asked for again (Jobs#answer with the fake LLM, through the
# helper as a device calls it, no router): what the request asked again
# says, an answer cut by max_tokens, an answer without <code>, and the cost
# of a call that runs out of time.
class TestRetry < Minitest::Test
  TMP = Dir.mktmpdir("asterism-tutor-retry")
  Minitest.after_run { FileUtils.rm_rf(TMP) }

  DOC = <<~RUBY.freeze
    class Counter < FmrbApp
      def on_create
        @n = 0
      end
    end
  RUBY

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

  def run_req(text, mode: "make", doc: nil)
    req = { "mode" => mode, "text" => text, "fw" => "3.1.0" }
    req["doc_text"] = doc if doc
    id = @srv.helper.ask(req, from: "d1")["ticket"]
    assert id
    t0 = Time.now
    sleep 0.05 until %w[done failed].include?(@srv.store.ticket(id)["state"]) || Time.now - t0 > 20
    [id, @srv.helper.result(id, from: "d1")]
  end

  def recs(id, ev) = @srv.log.records.select { _1["ticket"] == id && _1["ev"] == ev }

  # The user message of the n-th call (a String, or the text blocks).
  def prompt_of(n)
    c = @llm.seen[n][:messages].last[:content]
    c.is_a?(String) ? c : c.select { _1[:type] == "text" }.map { _1[:text] }.join("\n")
  end

  def test_max_tokens_default
    assert_equal 32_000, Tutor::Config::DEFAULTS["llm"]["max_tokens"]
    assert_equal 32_000, @cfg.dig("llm", "max_tokens")
    assert_operator @cfg.dig("llm", "timeout_s"), :>=, 300
  end

  def test_retry_restates_the_request_without_the_failed_answer
    id, r = run_req("[[syntax]] ボタンで数が増えるようにして", doc: DOC)
    assert_equal "doc", r["kind"], r.inspect
    assert_equal 2, @llm.seen.size
    again = prompt_of(1)
    # the request as it was sent: the mode, the child's text, the document
    # (asked as edits: make on a document)
    assert_includes again, Tutor::Prompt::EDIT_MODE_TEXT["make"]
    assert_includes again, "<child>\n[[syntax]] ボタンで数が増えるようにして\n</child>"
    assert_includes again, "<doc>\n1| class Counter < FmrbApp"
    assert_includes again, "構文の誤り"
    # the explain is about the child's document, never the answer they did not see
    assert_includes again, "子どもの今の文書"
    refute_match(/前の答えを(直|書き)/, again)
    # the failed answer is not in the messages of the next call
    msgs = @llm.seen[1][:messages]
    assert(msgs.none? { _1[:role] == "assistant" })
    assert_equal 1, msgs.count { _1[:content].to_s.include?("<child>") }
    retry_rec = recs(id, "retry")
    assert_equal ["problems"], retry_rec.map { _1["why"] }
    assert_equal again, retry_rec.first["prompt"]
  end

  def test_problems_quote_the_line_they_are_on
    _id, r = run_req("[[regexp]] アプリを作って")
    assert_equal "doc", r["kind"], r.inspect
    assert_includes prompt_of(1), "`if ev[:type].to_s =~ /mouse_up/`"
  end

  def test_cut_answer_is_asked_again_compact
    id, r = run_req("[[cut]] シューティングゲームを作って")
    assert_equal "doc", r["kind"], r.inspect
    assert_includes r["explain"], "2 回目"
    checks = recs(id, "check")
    assert_equal [false, true], checks.map { _1["ok"] }
    assert checks[0]["cut"]
    assert_equal "cut", checks[0]["problems"][0]["id"]
    again = prompt_of(1)
    assert_includes again, Tutor::Prompt::CUT_RULE
    assert_includes again, "<child>\n[[cut]] シューティングゲームを作って\n</child>"
    refute_includes again, Tutor::Prompt::NO_CODE_RULE
  end

  def test_answer_cut_every_time_fails_after_the_retries
    id, r = run_req("[[cut_always]] 大きなゲーム")
    assert_equal "check", r["error"], r.inspect
    assert_equal 3, recs(id, "llm").size
    assert(recs(id, "retry").all? { _1["why"] == "cut" })
  end

  def test_an_empty_code_is_asked_again
    _id, r = run_req("[[emptycode_once]] なにか作って")
    assert_equal "doc", r["kind"], r.inspect
    again = prompt_of(1)
    assert_includes again, Tutor::Prompt::NO_CODE_RULE
    refute_includes again, "<code> が無い"
  end

  # A question back (no <code>, no <edit>) is an answer for the device, not
  # a failed check: no retry.
  def test_a_question_back_is_an_answer
    [["make", nil], ["make", DOC], ["fix", DOC]].each do |mode, doc|
      id, r = run_req("[[nocode_once]] なにか", mode: mode, doc: doc)
      assert_equal "answer", r["kind"], r.inspect
      assert_includes r["explain"], "もう少し教えてください"
      assert_nil r["pieces"]
      assert_empty recs(id, "retry")
      assert_equal [true], recs(id, "check").map { _1["ok"] }
      assert recs(id, "check")[0]["asked_back"]
      res = recs(id, "result")[0]
      assert_equal "answer", res["result"]["kind"]
      assert res["used"]["asked_back"]
    end
    turns = @srv.store.talk("d1")
    refute_includes turns.last[1], "[文書"
  end

  def test_asked_back_needs_no_tags_and_an_explain
    pa = ->(t) { Tutor::Prompt.asked_back?(t, Tutor::Prompt.parse(t)) }
    assert pa.call("<explain>なにを作る?</explain>")
    assert pa.call("どんなゲームにしたい?")
    refute pa.call("<explain>作りました</explain>\n<code>\nclass A < FmrbApp")
    refute pa.call("<explain>x</explain><edit><old>\na\n")
    refute pa.call("")
  end

  def test_first_request_asks_for_code_when_the_request_is_clear
    %w[make fix].each do |m|
      assert_includes Tutor::Prompt::MODE_TEXT[m], "必ず <code> と </code>"
      assert_includes Tutor::Prompt::MODE_TEXT[m], "聞き返してよい"
      assert_includes Tutor::Prompt::EDIT_MODE_TEXT[m], "必ず <edit>"
    end
  end

  def test_retry_after_lookups_keeps_them_and_goes_after_the_results
    msgs = [{ role: "user", content: "req" },
            { role: "assistant", content: [{ type: "tool_use", id: "x", name: "search_source", input: {} }] },
            { role: "user", content: [{ type: "tool_result", tool_use_id: "x", content: "hit" }] }]
    jobs = Tutor::Jobs.allocate
    once = jobs.retry_messages(msgs, "#{Tutor::Prompt::RETRY_HEAD}one")
    twice = jobs.retry_messages(once, "#{Tutor::Prompt::RETRY_HEAD}two")
    assert_equal msgs[0, 2], twice[0, 2]
    last = twice.last[:content]
    assert_equal %w[tool_result text], last.map { _1[:type].to_s }
    assert last.last[:text].end_with?("two")
    plain = jobs.retry_messages([{ role: "user", content: "req" }], "again")
    assert_equal [{ role: "user", content: "again" }], plain
  end

  def test_timeout_is_counted_at_its_most
    id, r = run_req("[[llm_timeout]] 作って")
    assert_equal "llm", r["error"], r.inspect
    llm = recs(id, "llm")
    assert_equal 1, llm.size
    assert_equal "timeout", llm[0]["stop"]
    assert_equal 32_000, llm[0]["usage"]["out"]
    assert_in_delta llm[0]["cost_usd"], @srv.limits.cost_today, 1e-6
    assert_operator @srv.limits.cost_today, :>=, 32_000 * 0.5 / 1_000_000
  end
end
