///|
priv struct Pool {
  blocks : Array[FixedArray[Byte]]
  busy : Array[Bool]
}

///|
fn Pool::take(self : Pool) -> Int32 {
  for i in 0..<self.busy.length() {
    if !self.busy[i] {
      self.busy[i] = true
      return i
    }
  }
  -1
}

///|
fn Pool::release(self : Pool, i : Int32) -> Unit {
  guard self.busy[i] else { abort("double release") }
  self.busy[i] = false
}

///|
// Synchronous test sink. A body callback may span several blocks.
fn Pool::consume(self : Pool, input : BytesView) -> Bool {
  if input.length() == 0 {
    return true
  }
  let slot = self.take()
  guard slot >= 0 else { return false }
  let block = self.blocks[slot]
  let mut pos = 0
  while pos < input.length() {
    let n = (input.length() - pos).min(block.length())
    for j in 0..<n {
      block[j] = input[pos + j]
    }
    guard block[0] == 0x61 && block[n - 1] == 0x61 else { abort("data") }
    pos += n
  }
  self.release(slot)
  true
}

///|
fn interrupted() -> Unit {
  let parser = @http_parser.Parser::new(algorithm=Scalar) catch {
    _ => abort("new")
  }
  let part = b"POST /install HTTP/1.1\r\nHost: lab\r\nContent-Length: 3\r\n\r\na"
  ignore(
    parser.feed(part[:], on_request=fn(_) { Continue }, on_body=fn(_, _) {
      Continue
    }) catch {
      _ => abort("feed")
    },
  )
  parser.finish() catch {
    UnexpectedEof => return
    _ => abort("unexpected error")
  }
  abort("accepted incomplete upload")
}

///|
#export_name("openlepus_main")
pub fn run() -> Int32 {
  let pool : Pool = {
    blocks: [FixedArray::make(4096, 0), FixedArray::make(4096, 0)],
    busy: [false, false],
  }
  let a = pool.take()
  let b = pool.take()
  guard a >= 0 && b >= 0 && a != b && !pool.consume(b"a"[:]) else {
    abort("capacity")
  }
  pool.release(a)
  guard pool.take() == a else { abort("reuse") }
  pool.release(a)
  pool.release(b)
  guard pool.consume(Bytes::make(8193, 0x61)[:]) else { abort("span") }
  interrupted()
  for _ in 0..<3 {
    parse(pool)
  }
  guard !pool.busy[0] && !pool.busy[1] else { abort("busy") }
  0
}

///|
fn parse(pool : Pool) -> Unit {
  let p = @http_parser.Parser::new(algorithm=Scalar) catch { _ => abort("new") }
  let mut n = 0
  let mut total = 0
  let chunk = Bytes::make(1024, 0x61)
  for i in 0..<20482 {
    let data = if i == 0 {
      b"POST /install HTTP/1.1\r\nHost: lab\r\nContent-Len"
    } else if i == 1 {
      b"gth: 20971520\r\n\r\n"
    } else {
      chunk
    }
    ignore(
      p.feed(
        data[:],
        on_request=fn(_) {
          n += 1
          Continue
        },
        on_body=fn(buf, _) {
          guard pool.consume(buf) else { abort("busy") }
          total += buf.length()
          Continue
        },
      ) catch {
        _ => abort("feed")
      },
    )
  }
  p.finish() catch {
    _ => abort("finish")
  }
  guard n == 1 && total == 20971520 else { abort("count") }
}
