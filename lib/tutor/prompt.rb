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
                "答えには必ず <code> と </code> を書く (質問だけで返さない。頼みがあいまいなら、頼みに一番近い小さなアプリを作り、" \
                "<explain> で、次にどう頼めばよいかを短く伝える)。" \
                "文書の 1 行目から、アプリの設定のコメント (`#---fmrb` から `#---` まで。アプリの名前と Window の大きさ) を必ず置く。",
      "fix" => "使い方: 直してもらう。エラーと頼みに合わせて文書を直し、直した文書の全体を <code> に書く。" \
               "答えには必ず <code> と </code> を書く (質問だけで返さない)。" \
               "<explain> に、どこが違っていて、どう直したかを書く。直す必要の無い所は変えない。" \
               "先頭のアプリの設定のコメント (`#---fmrb` から `#---` まで) は端末が読む設定なので、消さずにそのまま残す " \
               "(変えるのは、名前や Window の大きさを変えてと頼まれたときの、その値だけ)。ほかのコメントも、頼まれていなければ消さない。"
    }.freeze

    def numbered(doc)
      w = doc.lines.size.to_s.size
      doc.lines.each_with_index.map { |l, i| format("%#{w}d| %s", i + 1, l.chomp) }.join("\n")
    end

    # The user message of one request. req: the device's Hash; doc: the
    # document's text (nil when none was sent).
    def request(req, doc)
      mode = req["mode"]
      out = +"#{MODE_TEXT.fetch(mode)}\n"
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
    NO_CODE_RULE = "<code> と </code> の間に、文書の全体を必ず書く。質問だけで返さない。頼みがあいまいなら、" \
                   "頼みに一番近い小さなアプリを作り、<explain> で、次にどう頼めばよいかを短く伝える。".freeze

    # The user message of an answer asked for again: the request as it was
    # sent (mode, the child's text, the document), what to avoid this time,
    # and an <explain> about the child's document, never about the answer
    # the child did not see.
    def retry_request(req, doc, why)
      mode = req["mode"]
      out = +RETRY_HEAD
      out << request(req, doc)
      out << "\n守ること:\n"
      code_mode = %w[make fix].include?(mode)
      if why["kind"] == "cut"
        out << "- #{code_mode ? CUT_RULE : CUT_SHORT}\n"
      else
        probs = why["problems"] || []
        if code_mode && probs.any? { _1["id"] == "no_code" }
          out << "- #{NO_CODE_RULE}\n"
          probs = probs.reject { _1["id"] == "no_code" }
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
      out << "- 答えの形はいつもと同じ (<explain> と、#{answer_parts(mode)})。\n"
      out << if code_mode
               "- <explain> には、子どもの今の文書 (空なら、空の文書) から何を作ったか・どう変えたかを書く。" \
                 "作り直したこと・前の答え・検査・答えが切れたことには触れない。\n"
             else
               "- <explain> には、子どもの頼みへの答えだけを書く。作り直したこと・前の答え・検査には触れない。\n"
             end
      out
    end

    def answer_parts(mode)
      case mode
      when "hint" then "<hint line=\"N\">"
      when "make", "fix" then "<code> に文書の全体"
      else "ほかのタグは無し"
      end
    end

    # {"explain" => text, "hints" => [{"line", "comment"}], "code" => text or nil}
    def parse(text)
      t = text.to_s
      explain = t[%r{<explain>(.*?)</explain>}m, 1]&.strip
      hints = t.scan(%r{<hint\s+line\s*=\s*"?(\d+)"?\s*>(.*?)</hint>}m).map { { "line" => _1.to_i, "comment" => _2.strip } }
      code = t[%r{<code>\n?(.*?)</code>}m, 1]
      if code
        code = code.sub(/\A\s*```[a-z]*\n/, "").sub(/\n```\s*\z/, "\n")
        code = "#{code.rstrip}\n"
      end
      explain = t.gsub(/<[^>]+>/, "").strip if explain.nil? && hints.empty? && code.nil?
      { "explain" => explain.to_s, "hints" => hints, "code" => code }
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
      s << "\n[文書の全体を返した]" if kind == "doc"
      s
    end
  end
end
