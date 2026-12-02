module Tutor
  # What goes to the LLM besides the bundle, and reading its answer.
  module Prompt
    TOOLS_RULES = File.read(File.expand_path("../../data/tools_ja.md", __dir__)).freeze
    # Put after the tool results of the last round of look-ups allowed.
    LOOKUP_DONE = "調べ物の上限に達した。これ以上は調べられない。ここまでの材料で、決まった形で答えて。".freeze
    # When the time left is short.
    LOOKUP_LATE = "時間が足りないので、これ以上は調べられない。ここまでの材料で、決まった形で答えて。".freeze

    module_function

    # The fixed text of every request (the same bytes for the same bundle).
    def system(bundle_text, tools:)
      tools ? "#{bundle_text}#{TOOLS_RULES}" : bundle_text
    end

    MODE_TEXT = {
      "ask" => "使い方: 質問。子どもの質問に答える。文書は変えない。<explain> だけを書く。",
      "hint" => "使い方: ヒント。文書のコードは変えず、考える手がかりを、コメントとして入れる行の組で返す。" \
                "<explain> と、1〜4 個の <hint line=\"N\"> を書く。" \
                "正しいコードや正しい名前をそのまま書かない (子どもが自分で気づけるように、どこを見るか・何と比べるか・" \
                "何を調べるかを書く)。<explain> も同じで、答えそのものは書かない。" \
                "エラーが付いていれば、エラーの原因に近い行にヒントを入れる。",
      "make" => "使い方: 作る。頼みのとおりのアプリを作り、文書の全体を <code> に書く。<explain> も書く。" \
                "今の文書があれば、それを元にしてよい。" \
                "頼みがはっきりしていれば、答えには必ず <code> と </code> を書く (少しあいまいなら、頼みに一番近い小さなアプリを作り、" \
                "<explain> で、次にどう頼めばよいかを短く伝える)。" \
                "頼みがあいまいすぎて、何を作るか決められないときだけは、<code> を書かずに、<explain> で短く聞き返してよい " \
                "(どう頼めばよいかの例を 1〜2 個添える)。" \
                "文書の 1 行目から、アプリの設定のコメント (`#---fmrb` から `#---` まで。アプリの名前と Window の大きさ) を必ず置く。",
      "fix" => "使い方: 直してもらう。エラーと頼みに合わせて文書を直し、直した文書の全体を <code> に書く。" \
               "直す所が分かれば、答えには必ず <code> と </code> を書く。" \
               "エラーも頼みも手がかりにならず、何を直すか決められないときだけは、<code> を書かずに、<explain> で短く聞き返してよい。" \
               "<explain> に、どこが違っていて、どう直したかを書く。直す必要の無い所は変えない。" \
               "先頭のアプリの設定のコメント (`#---fmrb` から `#---` まで) は端末が読む設定なので、消さずにそのまま残す " \
               "(変えるのは、名前や Window の大きさを変えてと頼まれたときの、その値だけ)。ほかのコメントも、頼まれていなければ消さない。"
    }.freeze

    def numbered(doc)
      w = doc.lines.size.to_s.size
      doc.lines.each_with_index.map { |l, i| format("%#{w}d| %s", i + 1, l.chomp) }.join("\n")
    end

    # "make" and "fix" on a document: the changes only, as <edit> blocks
    # (Edits), instead of the whole document. The host puts them into the
    # document and the device gets the whole of it, as before.
    EDIT_HEAD = "答えの形 (今の文書を変える): 文書の全体は書かない。変える所だけを <edit> で書く。".freeze
    EDIT_RULE = "#{EDIT_HEAD}\n" \
                "- 1 つの <edit> は、<old> と <new> の組。<old> には、今の文書から変える行を、そのまま写す " \
                "(行の頭の「数字|」は付けない。字下げも空白も変えない。行の一部ではなく、行の全体を写す)。" \
                "<new> には、その行の代わりに入れる行を書く。\n" \
                "- <old> は、文書の中で 1 か所だけに当たるようにする。`end` だけの行のように何度も出てくる行は、" \
                "前後の行も <old> に含める。\n" \
                "- 行を足すときは、足す場所の前か後の行を <old> に写し、<new> にはその行と足す行を書く。" \
                "行を消すときは、<new> を空にする。\n" \
                "- <edit> はいくつ書いてもよい。互いに同じ行を含めない。どの <old> も、送られた今の文書のままの行を写す " \
                "(前の <edit> で変えた後の行ではない)。上から順に並べる。\n" \
                "- 文書の大部分 (半分より多く) を作り変えるときだけ、<edit> の代わりに、<code> に文書の全体を書いてよい。\n" \
                "- 例 (4 行目の後に 1 行足す):\n" \
                "<edit>\n<old>\n    @n = 0\n</old>\n<new>\n    @n = 0\n    @step = 1\n</new>\n</edit>\n".freeze
    EDIT_MODE_TEXT = {
      "make" => "使い方: 作る。頼みのとおりのアプリになるように、今の文書を変える。変える所を <edit> で書き、<explain> も書く。" \
                "頼みがはっきりしていれば、答えには必ず <edit> を書く (少しあいまいなら、頼みに一番近い小さな変更をし、" \
                "<explain> で、次にどう頼めばよいかを短く伝える)。" \
                "頼みがあいまいすぎて、何をするか決められないときだけは、<edit> を書かずに、<explain> で短く聞き返してよい " \
                "(どう頼めばよいかの例を 1〜2 個添える)。" \
                "文書の 1 行目には、アプリの設定のコメント (`#---fmrb` から `#---` まで。アプリの名前と Window の大きさ) が要る。" \
                "無ければ <edit> で足す。",
      "fix" => "使い方: 直してもらう。エラーと頼みに合わせて文書を直し、直す所を <edit> で書く。" \
               "直す所が分かれば、答えには必ず <edit> を書く。" \
               "エラーも頼みも手がかりにならず、何を直すか決められないときだけは、<edit> を書かずに、<explain> で短く聞き返してよい。" \
               "<explain> に、どこが違っていて、どう直したかを書く。直す必要の無い所は変えない。" \
               "先頭のアプリの設定のコメント (`#---fmrb` から `#---` まで) は端末が読む設定なので、消さない " \
               "(変えるのは、名前や Window の大きさを変えてと頼まれたときの、その値だけ)。ほかのコメントも、頼まれていなければ消さない。"
    }.freeze

    # :edits for "make" and "fix" on a document that is not empty, else :code.
    def form_for(mode, doc)
      %w[make fix].include?(mode) && doc && !doc.strip.empty? ? :edits : :code
    end

    # The user message of one request. req: the device's Hash; doc: the
    # document's text (nil when none was sent); form: :edits asks for the
    # changes only (form_for), :code for the whole document.
    def request(req, doc, form: :code)
      mode = req["mode"]
      edits = form == :edits && EDIT_MODE_TEXT.key?(mode)
      out = +"#{edits ? EDIT_MODE_TEXT[mode] : MODE_TEXT.fetch(mode)}\n"
      out << EDIT_RULE if edits
      out << "答えの言葉: #{req['lang'] == 'en' ? 'English (simple words)' : '日本語'}\n\n"
      if doc && !doc.empty?
        out << "今の文書 (#{req['file'].to_s.empty? ? '無題' : req['file']}"
        out << "、カーソルは #{req['cy'].to_i + 1} 行目" if req["cy"].is_a?(Integer)
        out << "。行の頭の「数字|」は行番号で、文書の一部ではない):\n<doc>\n#{numbered(doc)}\n</doc>\n\n"
      elsif mode != "ask"
        out << "今の文書: 空 (まだ何も書いていない)\n\n"
      end
      err = req["error"].to_s
      out << "直前に実行したときのエラー:\n<error>\n#{err}\n</error>\n\n" unless err.empty?
      out << "子どもの文:\n<child>\n#{req['text']}\n</child>\n"
      out
    end

    # Why the last answer could not be used (Jobs#answer):
    #   {"kind" => "cut"}       stopped by max_tokens before it ended
    #   {"kind" => "problems", "problems" => [...], "code" => the answer's code or nil}
    RETRY_HEAD = "(この頼みへの答えを作り直す。作り直す前の答えは子どもに届いていない。" \
                 "子どもが知っているのは、下の頼みと、今の文書だけ。)\n\n".freeze
    CUT_RULE = "答えが長すぎて、最後まで書き終わらなかった。今度は短くまとめる: 考えるのは短くし、すぐ書き始める。" \
               "文書は省略せずに全体を書くが、`# AI: ` のコメントは要所だけを短く、同じ処理はメソッドにまとめ、" \
               "頼まれていない機能や飾りは足さない。<explain> も短く。最後に必ず </code> で閉じる。".freeze
    CUT_SHORT = "答えが長すぎて、最後まで書き終わらなかった。考えるのは短くし、短く答える。".freeze
    # An answer that opened <code> or <edit> and wrote nothing usable in it
    # (an answer with neither tag is a question back, Prompt.asked_back?).
    NO_CODE_RULE = "<code> と </code> の間に、文書の全体を必ず書く。".freeze
    CUT_EDITS = "答えが長すぎて、最後まで書き終わらなかった。考えるのは短くし、すぐ書き始める。変える所だけを <edit> で書き、" \
                "頼まれていない機能や飾りは足さない。<explain> も短く。".freeze
    NO_EDIT_RULE = "<edit> の中に、<old> と <new> を必ず書く。".freeze
    BOTH_RULE = "<edit> と <code> の両方は書かない。変える所だけを <edit> で書く。".freeze
    # The edits could not be put into the document, and the whole document
    # is asked for instead.
    WHOLE_RULE = "今度は <edit> を使わず、文書の全体を省略せずに <code> に書く。".freeze
    EDIT_WHY = {
      "not_found" => "この <old> の行が、今の文書に無い",
      "many" => "この <old> の行が、今の文書の %<count>d か所に当たる (1 か所に決まらない)",
      "overlap" => "この <edit> の <old> が、ほかの <edit> と同じ行を含む",
      "empty" => "この <old> が空",
      "form" => "この <edit> に <old> か <new> が無い"
    }.freeze

    # The user message of an answer asked for again: the request as it was
    # sent (mode, the child's text, the document), what to avoid this time,
    # and an <explain> about the child's document, never about the answer
    # the child did not see.
    #   {"kind" => "edits", "failures" => [...]}  edits that could not be put in (Edits.apply)
    # form: the form asked for this time (:edits, or :code; :code after
    # edits that failed is the whole document instead, WHOLE_RULE).
    def retry_request(req, doc, why, form: :code)
      mode = req["mode"]
      out = +RETRY_HEAD
      out << request(req, doc, form: form)
      out << "\n守ること:\n"
      code_mode = %w[make fix].include?(mode)
      edits = code_mode && form == :edits
      if why["kind"] == "cut"
        out << "- #{edits ? CUT_EDITS : (code_mode ? CUT_RULE : CUT_SHORT)}\n"
      elsif why["kind"] == "edits"
        if edits
          out << "- 次の <edit> は、今の文書に入れられない。<old> は今の文書から行をそのまま写し、1 か所に決まるようにする:\n"
          why["failures"].each do |f|
            what = format(EDIT_WHY.fetch(f["why"]), count: f["count"].to_i)
            quoted = f["old"].to_s.lines.first(8).map { "    #{_1.chomp}" }.join("\n")
            out << (quoted.strip.empty? ? "  - #{what}\n" : "  - #{what}:\n#{quoted}\n")
          end
        else
          out << "- #{WHOLE_RULE}\n"
        end
      else
        probs = why["problems"] || []
        out << "- #{WHOLE_RULE}\n" if why["whole"]
        if code_mode && probs.any? { _1["id"] == "no_code" }
          out << "- #{edits ? NO_EDIT_RULE : NO_CODE_RULE}\n"
          probs = probs.reject { _1["id"] == "no_code" }
        end
        if probs.any? { _1["id"] == "both" }
          out << "- #{BOTH_RULE}\n"
          probs = probs.reject { _1["id"] == "both" }
        end
        unless probs.empty?
          out << "- 次の書き方は、検査に通らない (端末の Ruby で動かない)。使わないで書く:\n"
          lines = why["code"].to_s.lines
          probs.each do |p|
            text = p["line"].to_i.positive? ? lines[p["line"].to_i - 1].to_s.strip : ""
            what = p["message"] || p["what"]
            what = "#{what} (#{p['found']})" if p["found"] && !p["message"]
            out << (text.empty? ? "  - #{what}\n" : "  - `#{text}` : #{what}\n")
          end
        end
      end
      out << "- 答えの形はいつもと同じ (<explain> と、#{answer_parts(mode, form)})。\n"
      out << if code_mode
               "- <explain> には、子どもの今の文書 (空なら、空の文書) から何を作ったか・どう変えたかを書く。" \
                 "作り直したこと・前の答え・検査・答えが切れたことには触れない。\n"
             else
               "- <explain> には、子どもの頼みへの答えだけを書く。作り直したこと・前の答え・検査には触れない。\n"
             end
      out
    end

    def answer_parts(mode, form = :code)
      case mode
      when "hint" then "<hint line=\"N\">"
      when "make", "fix" then form == :edits ? "変える所の <edit>" : "<code> に文書の全体"
      else "ほかのタグは無し"
      end
    end

    # {"explain" => text, "hints" => [{"line", "comment"}], "code" => text or nil,
    #  "edits" => Edits.parse (empty when there are none)}
    def parse(text)
      t = text.to_s
      explain = t[%r{<explain>(.*?)</explain>}m, 1]&.strip
      hints = t.scan(%r{<hint\s+line\s*=\s*"?(\d+)"?\s*>(.*?)</hint>}m).map { { "line" => _1.to_i, "comment" => _2.strip } }
      code = t[%r{<code>\n?(.*?)</code>}m, 1]
      if code
        code = code.sub(/\A\s*```[a-z]*\n/, "").sub(/\n```\s*\z/, "\n")
        code = "#{code.rstrip}\n"
      end
      edits = Edits.parse(t)
      explain = t.gsub(/<[^>]+>/, "").strip if explain.nil? && hints.empty? && code.nil? && edits.empty?
      { "explain" => explain.to_s, "hints" => hints, "code" => code, "edits" => edits }
    end

    # A "make" or "fix" answer that only asks back or declines: no <code>
    # and no <edit> tag at all (not even one left open), and something to
    # tell the child. It goes to the device as kind "answer".
    def asked_back?(text, parsed)
      t = text.to_s
      !t.match?(/<code\b|<edit\b|<old\b|<new\b/) && parsed["code"].nil? && parsed["edits"].empty? &&
        !parsed["explain"].to_s.strip.empty?
    end

    # A short form of a turn, kept for the next request (the talk).
    def talk_user(req, doc)
      s = +"(#{req['mode']}) #{req['text']}"
      s << " [文書 #{doc.lines.size} 行を付けた]" if doc && !doc.empty?
      s << " [エラーを付けた]" unless req["error"].to_s.empty?
      s
    end

    def talk_assistant(parsed, kind)
      s = +parsed["explain"].to_s
      s << "\n[ヒント #{parsed['hints'].size} 個を入れた]" if kind == "hint"
      if kind == "doc"
        n = parsed["applied"].to_i
        s << (n.positive? ? "\n[文書を #{n} か所変えて返した]" : "\n[文書の全体を返した]")
      end
      s
    end
  end
end
