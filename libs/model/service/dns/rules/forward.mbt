///|
/// The adapter must use the connected endpoints. Check the decoded
/// transaction ID, QR/opcode field and count before reading the question.
pub fn reply_header(
  expected : Int32,
  received : Int32,
  kind : Int32,
  questions : Int32,
) -> Bool where {
  proof_ensure: ok => {
    ok == (expected == received && kind == 0x8000 && questions == 1)
  },
} {
  expected == received && kind == 0x8000 && questions == 1
}

///|
/// The caller first checks that the four question bytes fit.
/// The normalized name comes from the compression-aware decoder.
pub fn same_question(
  same_name : Bool,
  end_offset : Int32,
  expected_end : Int32,
  qtype : Int32,
  expected_type : Int32,
  qclass : Int32,
  expected_class : Int32,
) -> Bool where {
  proof_ensure: ok => {
    ok ==
    (
      same_name &&
      end_offset == expected_end &&
      qtype == expected_type &&
      qclass == expected_class
    )
  },
} {
  same_name &&
  end_offset == expected_end &&
  qtype == expected_type &&
  qclass == expected_class
}

///|
pub fn can_advance(
  previous : Int64,
  now : Int64,
  timeout : Int64,
) -> Bool where {
  proof_require: 1L <= timeout && timeout <= 30000L,
  proof_require: previous >= 0L,
  proof_ensure: ok => {
    ok == (previous <= now && now + timeout <= 0x7fffffffffffffffL)
  },
  proof_ensure: ok => !ok || (now >= 0L && now + timeout > now),
} {
  previous <= now && now <= 0x7fffffffffffffffL - timeout
}

///|
#derive(Eq, Debug)
pub(all) enum Reception {
  Ignore
  Timeout
  Inspect
}

///|
/// The forwarder advances its clock only after checking generation and membership.
/// A stale completion cannot time out a replacement attempt.
pub fn reception(
  admitted : Bool,
  now : Int64,
  deadline : Int64,
) -> Reception where {
  proof_ensure: action => {
    match action {
      Ignore => !admitted
      Timeout => admitted && now >= deadline
      Inspect => admitted && now < deadline
    }
  },
} {
  if !admitted {
    Ignore
  } else if now >= deadline {
    Timeout
  } else {
    Inspect
  }
}

///|
pub fn can_start(
  count : Int32,
  limit : Int32,
) -> Bool where {
  proof_require: bounded(count, limit, 64),
  proof_ensure: ok => ok == (count < limit),
  proof_ensure: ok => !ok || bounded(count + 1, limit, 64),
} {
  count < limit
}

///|
pub fn evict(
  count : Int32,
  limit : Int32,
) -> Bool where {
  proof_require: bounded(count, limit, 256),
  proof_ensure: remove => remove == (count == limit),
  proof_ensure: remove => {
    if remove {
      count > 0 && bounded(count - 1, limit, 256)
    } else {
      bounded(count + 1, limit, 256)
    }
  },
} {
  count == limit
}

///|
/// Time since insertion is measured in milliseconds. A live hit can
/// subtract only whole seconds strictly below the shortest record TTL.
pub fn cache_live(
  elapsed : Int64,
  seconds : Int64,
) -> Bool where {
  proof_require: elapsed >= 0L,
  proof_require: 0L <= seconds && seconds <= 2147483647L,
  proof_ensure: live => live == (elapsed < seconds * 1000L),
  proof_ensure: live => {
    !live || (0L <= elapsed / 1000L && elapsed / 1000L < seconds)
  },
  proof_ensure: live => live || elapsed / 1000L >= seconds,
} {
  elapsed < seconds * 1000L
}

///|
/// An absent budget means the attempt no longer owns a socket. A zero
/// budget makes the owner retire it before acquiring a transport permit.
/// Reject a regressing boot clock before subtracting signed milliseconds.
pub fn wait_ms(
  generation : UInt64,
  issued : UInt64,
  active : Bool,
  previous : Int64,
  now : Int64,
  deadline : Int64,
) -> Int64? where {
  proof_ensure: budget => {
    match budget {
      None => !active || issued != generation
      Some(ms) =>
        active &&
        issued == generation &&
        ms >= 0L &&
        ms <= 30000L &&
        (ms == 0L || (now >= 0L && now >= previous && now + ms == deadline))
    }
  },
  proof_ensure: budget => {
    !active ||
    issued != generation ||
    now < 0L ||
    now < previous ||
    now >= deadline ||
    deadline - now > 30000L ||
    same_wait(budget, Some(deadline - now))
  },
} {
  if !active || !(issued == generation) {
    None
  } else if now < 0L || now < previous || now >= deadline {
    Some(0L)
  } else {
    let left = deadline - now
    if left <= 30000L {
      Some(left)
    } else {
      Some(0L)
    }
  }
}
