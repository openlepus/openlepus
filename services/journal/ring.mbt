///|
/// A single producer ring per process. A wakeup contains neither data nor a
/// snapshot. Producers never wait for a disk write, reader or free capacity.
struct Writer {
  writer : @model.JournalWriter
  rows : FixedArray[@model.JournalEntry?]
  pending : @async.Queue[Unit]
  mut seq : Int32
  mut dropped : Int32
  mut failures : Int32
  mut published : Int32
  mut repeats : Int32
  mut uptime : UInt64
}

///|
pub fn Writer::Writer(writer : @model.JournalWriter) -> Writer {
  {
    writer,
    rows: FixedArray::make(@model.JOURNAL_CAPACITY, None),
    pending: @async.Queue(kind=DiscardLatest(1)),
    seq: 0,
    dropped: 0,
    failures: 0,
    published: 0,
    repeats: 0,
    uptime: 0UL,
  }
}

///|
fn Writer::wake(self : Writer) -> Unit {
  // The queue belongs to the writer for its lifetime and is never closed.
  ignore(try! self.pending.try_put(()))
}

///|
fn Writer::append(
  self : Writer,
  subject : @model.EventSubject,
  kind : @model.EventKind,
  operation : String?,
  now : UInt64,
) -> Unit {
  self.wake()
  if (operation is Some(id) && !@model.journal_id_valid(id)) ||
    self.seq == 2147483647 {
    self.dropped = self.dropped.min(2147483646) + 1
    return
  }
  let size = self.rows.length()
  if self.seq > 0 &&
    kind
    is (Missing | Repairing | Unknown | SaveFailed | Failed | DurabilityUnknown) &&
    self.rows[(self.seq - 1) % size] is Some(row) &&
    row.kind == kind &&
    row.subject == subject &&
    row.operation == operation &&
    row.count < 2147483647 {
    self.rows[(self.seq - 1) % size] = Some({
      ..row,
      count: row.count + 1,
      last: now,
    })
    return
  }
  self.rows[self.seq % size] = Some({
    seq: self.seq + 1,
    subject,
    kind,
    operation,
    first: now,
    last: now,
    count: 1,
  })
  self.seq += 1
}

///|
fn seconds() -> UInt64 {
  @async.now().max(0L).reinterpret_as_uint64() / 1000UL
}

///|
pub fn Writer::record(
  self : Writer,
  subject : @model.EventSubject,
  kind : @model.EventKind,
  operation~ : String? = None,
) -> Unit {
  self.append(subject, kind, operation, seconds())
}

///|
/// This counter remains available even if the publication directory is
/// unavailable. Never record a log event about failure to write the log.
pub fn Writer::failures(self : Writer) -> Int32 {
  self.failures
}

///|
/// Only the writer reads /proc/uptime. Convert each pending timestamp once
/// from its queued age. Clamp clock corrections to the previous observation
/// and the current uptime. Published history never exposes host wall time.
fn Writer::snapshot(
  self : Writer,
  boot : String,
  generation : String,
  uptime : UInt64,
  now : UInt64,
) -> @model.JournalWindow {
  fn stamp(queued : UInt64) -> UInt64 {
    let age = now - now.min(queued)
    self.uptime.max(uptime - uptime.min(age))
  }
  let entries = []
  let evicted = (self.seq - self.rows.length()).max(0)
  for i in evicted..<self.seq {
    let slot = i % self.rows.length()
    let row = self.rows[slot].unwrap()
    if row.seq > self.published ||
      (row.seq == self.published && row.count > self.repeats) {
      let first = if row.seq > self.published {
        stamp(row.first)
      } else {
        row.first
      }
      let last = first.max(stamp(row.last))
      let fixed = { ..row, first, last, }
      self.rows[slot] = Some(fixed)
      self.published = row.seq
      self.repeats = row.count
      self.uptime = last
      entries.push(fixed)
    } else {
      entries.push(row)
    }
  }
  {
    writer: self.writer,
    boot,
    generation,
    entries,
    evicted,
    dropped: self.dropped,
    failures: self.failures,
    stale: false,
  }
}
