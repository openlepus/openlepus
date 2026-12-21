///|
/// After the typed upgrade the channel carries WebSocket frames. Use the
/// same one-reader, one-writer subscription lifetime as the host demo.
async fn watch(stream : @raw_fd.RawFdStream, hub : @feed.Hub) -> Unit {
  let lock = @async.Mutex()
  async fn send(frame : @ws.Frame) -> Unit {
    @async.with_timeout(5000, () => {
      lock.acquire()
      defer lock.release()
      stream.write(frame.encode())
    })
  }
  async fn shut(status : Int32, reason : String) -> Unit {
    send({ fin: true, opcode: Close, payload: @ws.close(status, reason~), })
  }
  @async.with_timeout(5000, () => {
    stream.write(@protocol.Answer::new(101, 0).encode())
  })
  let subscription = hub.connect()
  defer subscription.close()
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      while true {
        let frame = subscription.next()
        send({ fin: true, opcode: Text, payload: @utf8.encode(frame.encode()), })
      }
    })
    let reader = @ws.Reader::new(limit=4096)
    while true {
      guard stream.peek() is Some(_) else { return }
      let done = @async.with_timeout(5000, () => {
        while true {
          let mut need = 2
          let next = for ;; {
            let data = stream.peek_at_least(need)
            // The dashboard accepts text only. Reject binary at the
            // masked header, even when its payload is incomplete or huge.
            if reader.kind is None && binary_header_size(data) is Some(size) {
              if data.length() < size {
                need = size
                continue
              }
              shut(1003, "")
              return true
            }
            if @ws.decode(data, limit=4096) is Some((frame, used)) {
              ignore(stream.drop_exactly(used))
              break reader.feed(frame)
            }
            guard data.length() < 4110 else { fail("oversized frame") }
            need = data.length() + 1
          }
          if next.reply is Some(frame) {
            send(frame)
          }
          match next.message {
            None if reader.kind is None => return false
            None => continue
            Some(Close(..)) => return true
            Some(Binary(_)) => {
              shut(1003, "")
              return true
            }
            Some(Text(text)) => {
              let command = @model.decode_command(text) catch {
                _ => {
                  shut(1008, "Invalid dashboard command")
                  return true
                }
              }
              subscription.apply(command)
              return false
            }
          }
        }
        true
      }) catch {
        err if err is @ws.Refused::Protocol(_) => {
          shut(1002, "")
          return
        }
        err if err is @ws.Refused::Payload(_) => {
          shut(1007, "")
          return
        }
        err if err is @ws.Refused::Exceeded(..) => {
          shut(1009, "")
          return
        }
        err => raise err
      }
      if done {
        return
      }
    }
  })
}

///|
fn binary_header_size(data : BytesView) -> Int32? {
  guard data is [0x02 | 0x82, first, ..] && first >= 0x80 else { return None }
  match first {
    0xfe if data is [_, _, u16be(n), ..] && n < 126 => None
    0xff if data is [_, _, i64be(n), ..] && n < 65536L => None
    0xfe => Some(8)
    0xff => Some(14)
    _ => Some(6)
  }
}
