module Tutor
  # Changes to the document the device sent, as the LLM writes them in
  # "make" and "fix" (instead of the whole document):
  #
  #   <edit>
  #   <old>
  #   lines copied from the document as they are
  #   </old>
  #   <new>
  #   the lines that take their place (empty: they are deleted)
  #   </new>
  #   </edit>
  #
  # one or more per answer. They are applied strictly, every one to the
  # document as it was sent: the old lines must be found there exactly once
  # (line by line; whitespace at the end of a line and CRLF do not count),
  # and no two edits may share a line. One that fails makes the whole answer
  # fail (nothing half applied reaches the device). The only other leniency:
  # old lines copied with the prompt's line numbers ("12| ") are read without
  # them when every old line has one.
  module Edits
    NUMBER = /\A *\d+\|(?: |\z)/

    module_function

    # [{"old" => [lines] or nil, "new" => [lines] or nil}] in the answer's order.
    def parse(text)
      text.to_s.scan(%r{<edit>(.*?)</edit>}m).map do |(body)|
        { "old" => block(body[%r{<old>(.*?)</old>}m, 1]), "new" => block(body[%r{<new>(.*?)</new>}m, 1]) }
      end
    end

    # The lines between <old> and </old>: the newline right after the tag
    # and the one before the closing tag are the tags' own.
    def block(s)
      return nil if s.nil?
      s = s.gsub("\r\n", "\n").sub(/\A[ \t]*\n/, "").sub(/\n[ \t]*\z/, "")
      return [] if s.empty?
      s.split("\n", -1)
    end

    # {"doc" => the new text or nil, "failures" => [{"i", "why", "old", "count"}],
    #  "numbered" => edits read without their line numbers}
    def apply(doc, edits)
      lines = doc.lines
      keys = lines.map { _1.chomp.rstrip }
      eol = doc.include?("\r\n") ? "\r\n" : "\n"
      failures = []
      spans = []
      numbered = 0
      edits.each_with_index do |e, i|
        old = e["old"]
        new = e["new"]
        if old.nil? || new.nil?
          failures << { "i" => i, "why" => "form", "old" => old&.join("\n") }
          next
        end
        if old.all? { _1.strip.empty? }
          failures << { "i" => i, "why" => "empty", "old" => old.join("\n") }
          next
        end
        at = find(keys, old)
        if at.empty? && old.all? { _1.match?(NUMBER) }
          old = old.map { _1.sub(NUMBER, "") }
          new = new.map { _1.sub(NUMBER, "") }
          at = find(keys, old)
          numbered += 1 if at.size == 1
        end
        if at.size != 1
          failures << { "i" => i, "why" => at.empty? ? "not_found" : "many", "count" => at.size, "old" => e["old"].join("\n") }
          next
        end
        spans << { "i" => i, "from" => at[0], "to" => at[0] + old.size, "new" => new, "old" => e["old"].join("\n") }
      end
      spans.sort_by { _1["from"] }.each_cons(2) do |a, b|
        failures << { "i" => b["i"], "why" => "overlap", "old" => b["old"] } if b["from"] < a["to"]
      end
      return { "doc" => nil, "failures" => failures.sort_by { _1["i"] }, "numbered" => numbered } unless failures.empty?

      out = lines.dup
      spans.sort_by { -_1["from"] }.each do |s|
        repl = s["new"].map { "#{_1}#{eol}" }
        # the document's last line had no newline: neither has what replaces it
        repl[-1] = repl[-1].chomp(eol) if s["to"] == lines.size && !lines.last.end_with?("\n") && !repl.empty?
        out[s["from"]...s["to"]] = repl
      end
      { "doc" => out.join, "failures" => [], "numbered" => numbered }
    end

    # The indexes where the old lines are (compared without trailing whitespace).
    def find(keys, old)
      want = old.map(&:rstrip)
      n = want.size
      return [] if n > keys.size
      (0..keys.size - n).select { |i| keys[i, n] == want }
    end
  end
end
