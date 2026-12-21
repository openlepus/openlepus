///|
/// An observation at one address. Owner numbers stand for equivalence
/// classes of Client keys. Offer deadlines on a binding belong to that
/// same key, a condition checked when projecting the real store.
#derive(Eq, Debug)
pub(all) enum Cell {
  Free
  Checking(Int32, UInt64, UInt64)
  Pending(Int32, UInt64)
  Assigned(Int32, UInt64, UInt64?)
  Held(UInt64)
  Quarantined(UInt64)
}

///|
/// One elementary edit. Expiry precedes dispatch. A failed probe or
/// withdrawal can remove a promise, but never an existing binding.
#derive(Eq, Debug)
pub(all) enum Edit {
  Discover(Int32)
  Probe(UInt64, Bool)
  Withdraw(Int32)
  Grant(Int32)
  Release(Int32)
  Decline(Int32)
  Tick
  Retire
}

///|
#proof_pure
fn live(deadline : UInt64, now : UInt64, guard_second : Bool) -> Bool {
  deadline > now || (deadline == now && guard_second)
}

///|
/// This relation checks a changed row. Unchanged rows are stuttering steps.
/// It neither chooses a candidate nor produces an action or reply.
pub fn allows(
  prior : Cell,
  next : Cell,
  edit : Edit,
  now : UInt64,
  guard_second : Bool,
) -> Bool where {
  proof_ensure: accepted => {
    !accepted || safe(prior, next, edit, now, guard_second)
  },
} {
  match (prior, next, edit) {
    (Free, Checking(who, _, until), Discover(key)) =>
      who == key && until == now + 2UL
    (Free, Pending(who, until), Discover(key)) =>
      who == key && until == now + 60UL
    (Checking(who, token, limit), Pending(client, until), Probe(id, current)) =>
      current &&
      token == id &&
      now < limit &&
      who == client &&
      until == now + 60UL
    (Checking(_, token, limit), Quarantined(until), Probe(id, current)) =>
      current && token == id && now < limit && until == now + 600UL
    (Checking(_, token, limit), Free, Probe(id, current)) =>
      current && token == id && now < limit
    (Checking(who, _, _), Free, Withdraw(key))
    | (Pending(who, _), Free, Withdraw(key))
    | (Assigned(who, _, _), Free, Release(key)) => who == key
    (Pending(who, _), Quarantined(until), Decline(key))
    | (Assigned(who, _, _), Quarantined(until), Decline(key)) =>
      who == key && until == now + 600UL
    (Pending(who, _), Pending(client, until), Discover(key)) =>
      who == key && client == key && until == now + 60UL
    (Assigned(who, deadline, _), Assigned(client, until, Some(_)), Discover(key)
    )
    | (Assigned(who, deadline, _), Assigned(client, until, None), Withdraw(key)) =>
      who == key && client == key && deadline == until
    (Pending(who, limit), Assigned(client, until, None), Grant(key)) =>
      who == key && client == key && now < limit && until > now
    (Assigned(who, deadline, _), Assigned(client, until, None), Grant(key)) =>
      who == key && client == key && until >= deadline && until > now
    (Assigned(who, deadline, _), Held(until), Grant(key)) =>
      who == key && until == deadline
    (Checking(_, _, limit), Free, Tick) | (Pending(_, limit), Free, Tick) =>
      now >= limit
    (Quarantined(deadline), Free, Tick) | (Held(deadline), Free, Tick) =>
      !live(deadline, now, guard_second)
    (Assigned(_, deadline, extra), Free, Tick) =>
      !live(deadline, now, guard_second) &&
      (match extra {
        None => true
        Some(d) => d <= now
      })
    (Assigned(who, deadline, Some(d)), Pending(client, until), Tick) =>
      !live(deadline, now, guard_second) &&
      who == client &&
      d == until &&
      now < d
    (Assigned(who, deadline, Some(d)), Assigned(client, until, None), Tick) =>
      live(deadline, now, guard_second) &&
      d <= now &&
      who == client &&
      deadline == until
    (Checking(_, _, _), Free, Retire) | (Pending(_, _), Free, Retire) => true
    (Assigned(who, deadline, _), Assigned(client, until, None), Retire) =>
      who == client && deadline == until
    _ => false
  }
}
