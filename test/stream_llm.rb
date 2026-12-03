require "socket"
require "json"

# A stand-in for the Anthropic Messages API that streams its answer slowly
# (server-sent events), so the gem's real LLM path (LLM::Anthropic, the
# SDK's stream) runs as it does against a long answer: `rate` text deltas a
# second for `secs` seconds, then the given tail (e.g. "<code>...</code>").
# The gem points at it with ANTHROPIC_BASE_URL.
class StreamLLM
  attr_reader :port, :requests

  def initialize(secs:, rate: 250, tail: "")
    @secs = secs
    @rate = rate
    @tail = tail
    @requests = 0
    @server = TCPServer.new("127.0.0.1", 0)
    @port = @server.addr[1]
    @thread = Thread.new { loop { Thread.new(@server.accept) { serve(_1) } } }
  end

  def url = "http://127.0.0.1:#{@port}"

  def close
    @thread.kill
    @server.close
  end

  private

  def event(c, h) = c.write("event: #{h[:type]}\ndata: #{JSON.generate(h)}\n\n")

  def delta(c, text) = event(c, type: "content_block_delta", index: 0, delta: { type: "text_delta", text: text })

  def serve(c)
    len = 0
    while (l = c.gets) && l != "\r\n"
      len = l.split(":", 2)[1].to_i if l =~ /\Acontent-length:/i
    end
    c.read(len)
    @requests += 1
    c.write("HTTP/1.1 200 OK\r\ncontent-type: text/event-stream\r\nconnection: close\r\n\r\n")
    event(c, type: "message_start", message: { id: "msg_test", type: "message", role: "assistant", model: "stream-test",
                                               content: [], stop_reason: nil, stop_sequence: nil,
                                               usage: { input_tokens: 100, output_tokens: 1 } })
    event(c, type: "content_block_start", index: 0, content_block: { type: "text", text: "" })
    delta(c, "<explain>")
    n = (@secs * @rate).to_i
    t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    n.times do |i|
      delta(c, i.zero? ? "long answer" : " word")
      wait = t0 + (i + 1).to_f / @rate - Process.clock_gettime(Process::CLOCK_MONOTONIC)
      sleep wait if wait.positive?
    end
    "</explain>\n#{@tail}".scan(/.{1,40}/m).each { delta(c, _1) }
    event(c, type: "content_block_stop", index: 0)
    event(c, type: "message_delta", delta: { stop_reason: "end_turn", stop_sequence: nil }, usage: { output_tokens: n })
    event(c, type: "message_stop")
  rescue IOError, SystemCallError
    nil
  ensure
    c.close rescue nil
  end
end
