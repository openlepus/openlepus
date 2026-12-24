///|
test "one cold TF trace requires ordered boot, complete loads and service readiness" {
  let env = "Loading Environment from MMC... Reading from MMC(0)... OK"
  let start = [
    "F0: 102B 0000", "F5: 0000 0000", "NOTICE:  BL2: v2.13.0 (mt7986-sdmmc-ddr4)",
    "NOTICE:  WDT: Cold boot", "U-Boot 2025.10", env, env,
  ]
  let finish = [
    "Starting kernel ...", "init: ready pid=1", "BPI-R3 microSD state and switch ports ready",
    "https ready", "routing ready wan=wan lan=lan0",
  ]
  fn read(n : Int32) -> String {
    "MMC read: dev # 0, block # \{n}, count 46 ... 46 blocks read: OK"
  }
  let raw = [read(131072), read(262144), read(524288)]
  let fit = [read(131072)]
  for name in ["kernel", "ramdisk", "fdt"] {
    fit.append([
      "## Loading " + name + " (any) from FIT Image at 58000000 ...",
      "   Verifying Hash Integrity ... sha256+ OK",
    ])
  }
  for (kind, loads) in [("raw", raw), ("fit", fit)] {
    let lines = [..start, ..loads, ..finish]
    fn valid(rows : Array[String], paired : Bool) -> Bool {
      (Some(trace(kind, @utf8.encode(rows.join("\r\n")), paired~)) catch {
        _ => None
      })
      is Some(_)
    }
    assert_true(valid(lines, false))
    let id = "Wired device " +
      "a".repeat(32) +
      " certificate SHA256 " +
      "b".repeat(64)
    let at = lines.length() - 3
    let before = lines[:at]
    let after = lines[at:]
    let pair = [..before, id, ..after]
    assert_true(valid(pair, true))
    assert_false(valid(lines, true))
    assert_false(valid([..lines[:at - 1], id, ..lines[at - 1:]], true))
    assert_false(valid([..before, id, id, ..after], true))
    assert_false(
      valid([..before, id[:id.length() - 1].to_owned(), ..after], true),
    )
    assert_false(valid([..pair, "Kernel panic - not syncing"], true))
    assert_false(
      valid(
        [
          ..before,
          id[:65].to_owned() + " eth0: Link is Up",
          id[65:].to_owned(),
          ..after,
        ],
        true,
      ),
    )
    let split = [
      "Loading Environment from MMC... unable to read ssr", "unable to read ssr",
      "Reading from redundant MMC(0)... OK",
    ]
    assert_true(valid([..lines[:5], ..split, ..lines[6:]], false))
    assert_false(valid([..lines[:5], ..split[1:], ..lines[6:]], false))
    assert_false(
      valid(
        [..lines[:5], split[0], "MMC read failed", split[2], ..lines[6:]],
        false,
      ),
    )
    for i in 0..<lines.length() {
      assert_false(valid([..lines[:i], ..lines[i + 1:]], false))
    }
    assert_false(valid([..lines, ..lines], false))
    assert_false(valid([..start, ..loads.rev(), ..finish], false))
    assert_false(
      valid(
        [
          ..start,
          read(131072).replace_all(old="46 blocks", new="4 blocks"),
          ..loads[1:],
          ..finish,
        ],
        false,
      ),
    )
    for
      reason in [
        "MT7986>", "TFTP from server", "ERROR: MSDC: timeout", "System halt!", "Bad Data Hash",
      ] {
      let data = @utf8.encode(
        [..start, reason + " private", ..loads, ..finish].join("\n"),
      )
      guard (Ok(trace(kind, data)) catch { e => Err(e) }) is Err(e) else {
        fail("accepted boot error")
      }
      assert_false(e.to_string().contains("private"))
    }
    assert_false(
      valid([..start, ..if kind == "raw" { fit } else { raw }, ..finish], false),
    )
  }
  assert_true(
    (Some(trace("raw", Bytes::make(LIMIT + 1, 0))) catch { _ => None }) is None,
  )
}
