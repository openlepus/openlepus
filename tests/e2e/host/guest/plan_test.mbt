///|
fn expected(
  suites : Array[String],
  board~ : Bool = false,
  storage~ : Bool = false,
  full_trials~ : Bool = false,
) -> Json {
  {
    "board": Json::boolean(board),
    "storage": Json::boolean(storage),
    "full_trials": Json::boolean(full_trials),
    "suites": Json::array(suites.map(Json::string)),
  }
}

///|
async fn plan(
  paths : Array[String],
  event~ : String = "pull_request",
  toolchain~ : String = "pinned",
  boots~ : String = "0",
  board~ : Bool = false,
  invalid~ : Bool = false,
) -> Json {
  let dir = @fs.tmpdir(prefix="guest-plan-")
  defer @fs.remove(dir, recursive=true)
  if !paths.is_empty() {
    @fs.write_text(dir + "/guest-paths", paths.join("\u0000") + "\u0000")
  }
  let result = @process.run(
    "bash",
    [".github/ci/guest-plan.sh"],
    cwd=@lab.root,
    inherit_env=false,
    extra_env={
      "PATH": @env.get_env_var("PATH").unwrap(),
      "RUNNER_TEMP": dir,
      "GITHUB_STEP_SUMMARY": dir + "/summary",
      "GITHUB_EVENT_NAME": event,
      "TOOLCHAIN": toolchain,
      "BOARD_ONLY": board.to_string(),
      "HTTPS_BOOTS": boots,
    },
  )
  if invalid {
    assert_true(result.exit_code != 0)
    return Json::null()
  }
  assert_eq(result.exit_code, 0)
  @json.parse(@fs.read_text(dir + "/selection.json"))
}

///|
async test "ordinary PRs boot the device and combine storage, board and firmware risks" {
  assert_eq(plan(["README.md", "docs/sample.txt"]), expected([]))
  assert_eq(plan(["apps/dashboard/main.mbt"]), expected(["smoke"]))
  assert_eq(
    plan(["docs/testing.md", "apps/network/store.mbt"]),
    expected(["smoke"], storage=true),
  )
  assert_eq(plan(["apps/network/board.mbt"]), expected(["smoke"], board=true))
  for
    path in [
      "tests/e2e/host/bpi_r3/lan_test.mbt", "tests/e2e/browser/routing/board.mbt",
    ] {
    assert_eq(plan([path]), expected(["smoke"], board=true))
  }
  assert_eq(
    plan(["apps/network/router.mbt", "tests/e2e/host/lan/dhcpclient_test.mbt"]),
    expected(["network", "smoke"]),
  )
  for
    path in [
      "apps/network/internal/supervisor/controller.mbt", "tests/e2e/host/lan/providers_test.mbt",
    ] {
    assert_eq(plan([path]), expected(["services", "smoke"]))
  }
  assert_eq(
    plan(["apps/rescue/server/server.mbt", "apps/network/persistence.mbt"]),
    expected(
      ["boot", "efi", "install", "media", "media-checks", "rescue", "smoke"],
      board=true,
      storage=true,
    ),
  )
}

///|
async test "the manager adapter and operation results retain the same update coverage" {
  for
    path in [
      "dashboard/update.mbt", "operations/activity.mbt", "operations/update.mbt",
    ] {
    assert_eq(
      plan(["apps/manager/internal/" + path]),
      expected(["boot", "efi", "install", "smoke"]),
    )
  }
}

///|
async test "Rescue changes select the affected guest profiles" {
  assert_eq(
    plan(["tests/e2e/host/rescue/rescue_dns_test.mbt"]),
    expected(["boot", "install", "media", "media-checks", "rescue", "smoke"]),
  )
  for path in ["public/mark.webp", "diagnostics/main.mbt"] {
    assert_eq(
      plan(["apps/dashboard/" + path]),
      expected(["efi", "rescue", "smoke"]),
    )
  }
  for path in ["recovery/main.mbt", "transfer/main.mbt", "transport/host.mbt"] {
    assert_eq(
      plan(["apps/dashboard/" + path]),
      expected(["boot", "efi", "install", "rescue", "smoke"]),
    )
  }
  for
    path in [
      "libs/web/pages/update.mbt", "apps/manager/rescue_pages/main.mbt", "libs/model/ui/i18n.mbt",
    ] {
    assert_eq(plan([path]), expected(["efi", "install", "rescue", "smoke"]))
  }
}

///|
async test "request deadlines and confirmation changes run production trial windows before merge" {
  for event in ["pull_request", "merge_group"] {
    for
      path in [
        "apps/dashboard/settings.mbt", "apps/dashboard/wireless.mbt", "apps/dashboard/trial.mbt",
        "tests/e2e/browser/routing/wireless.mbt",
      ] {
      assert_eq(
        plan([path], event~),
        expected(["network", "smoke"], full_trials=true),
      )
    }
    let transfer = "apps/manager/internal/scripts/compile.mbt"
    assert_eq(
      plan([transfer], event~),
      expected(
        ["boot", "efi", "install", "network", "rescue", "smoke"],
        full_trials=true,
      ),
    )
    // A broad selection must not stop scanning before a timing-sensitive path.
    for paths in [["moon.work", transfer], [transfer, "moon.work"]] {
      assert_eq(
        plan(paths, event~),
        expected(
          [
            "boot", "efi", "install", "media", "media-checks", "native", "network",
            "rescue", "services",
          ],
          board=true,
          full_trials=true,
        ),
      )
    }
  }
}

///|
async test "shared inputs, unknown paths, main and normal dispatch retain all suites" {
  let all = expected(
    [
      "boot", "efi", "install", "media", "media-checks", "native", "network", "rescue",
      "services",
    ],
    board=true,
  )
  for
    path in [
      ".github/workflows/guest.yml", "tools/firmware.mbtx", "moon.work", "new\npath",
      "apps/manager/moon.pkg",
    ] {
    assert_eq(plan(["apps/network/store.mbt", path]), all)
  }
  for event in ["push", "workflow_dispatch"] {
    assert_eq(plan([], event~), all)
  }
  ignore(plan([], invalid=true))
}

///|
async test "clean build and first-request dispatch keep their narrower runner plans" {
  assert_eq(plan([], toolchain=""), expected(["all", "rescue"], board=true))
  let event = "workflow_dispatch"
  assert_eq(plan([], event~, boots="2"), expected(["first-https"]))
  ignore(plan([], event~, boots="51", invalid=true))
  ignore(plan([], event~, boots="2", board=true, invalid=true))
}

///|
async fn selected_matrix(
  suites : Array[String],
  storage~ : Bool = false,
) -> Json {
  let script =
    #|set -eo pipefail
    #|jq -r -f .github/ci/guest-matrix.jq <<< "$PLAN" | sed -n 's/^matrix=//p'
  let result = @process.run(
    "bash",
    ["-c", script],
    cwd=@lab.root,
    inherit_env=false,
    extra_env={
      "PATH": @env.get_env_var("PATH").unwrap(),
      "PLAN": expected(suites, storage~).stringify(),
    },
    stdout=Collect,
    accepted_exit_code=c => c == 0,
  )
  @json.parse(result.stdout_text())
}

///|
async test "selected EFI profiles run independently while clean builds stay serial" {
  let efi = selected_matrix(["efi", "rescue"])
  assert_true(
    efi
    is {
      "include": [
        { "name": "efi", "profile": "base", "efi": true, .. },
        { "name": "efi-maintenance", "profile": "maintenance", "efi": true, .. },
        { "name": "efi-development", "profile": "development", "efi": true, .. },
      ],
      ..
    },
  )
  let clean = selected_matrix(["all", "rescue"])
  assert_true(
    clean
    is {
      "include": [
        {
          "suite": "all",
          "reference": true,
          "media": "media",
          "efi": true,
          "boot": true,
          "install": true,
          ..
        },
      ],
      ..
    },
  )
  let smoke = selected_matrix(["smoke"])
  assert_true(
    smoke
    is {
      "include": [{ "suite": "smoke", "smoke": true, "reference": false, .. }],
      ..
    },
  )
}

///|
async test "only comparison suites request the extra package store" {
  let plan = selected_matrix(
    ["smoke", "network", "boot", "first-https", "native", "services", "install"],
    storage=true,
  )
  assert_true(
    plan
    is {
      "include": [
        { "suite": "smoke", "reference": true, .. },
        { "suite": "network", "reference": true, .. },
        { "suite": "boot", "reference": true, .. },
        { "suite": "first-https", "reference": true, .. },
        { "suite": "native", "reference": true, .. },
        { "suite": "services", "reference": false, .. },
        { "suite": "install", "reference": false, .. },
      ],
      ..
    },
  )
}

///|
async fn commands(suite : String) -> Array[String] {
  guard selected_matrix([suite]) is { "include": [row], .. } else {
    fail("expected one LAN job")
  }
  let script =
    #|moon() { echo "$OPENLEPUS_SERVICES moon $*"; }
    #|source .github/ci/lan.sh
  let result = @process.run(
    "bash",
    ["-c", script],
    cwd=@lab.root,
    inherit_env=false,
    extra_env={
      "OPENLEPUS_BUILD_DIR": ".",
      "MODE": "full",
      "SMOKE": (row is { "smoke": true, .. }).to_string(),
      "NATIVE": (row is { "native": true, .. }).to_string(),
      "SERVICES": (row is { "services": true, .. }).to_string(),
    },
    stdout=Collect,
    accepted_exit_code=c => c == 0,
  )
  let rows = result
    .stdout_text()
    .trim()
    .split("\n")
    .map(s => s.to_owned())
    .to_array()
  rows.sort()
  rows
}

///|
async test "a cold build runs the same native LAN checks as the two parallel jobs" {
  let all = commands("all")
  let parts = commands("native")
  parts.append(commands("services"))
  parts.sort()
  assert_eq(all, parts)
  for i, row in all {
    assert_true(row.has_prefix("native "))
    if i > 0 {
      assert_true(all[i - 1] != row)
    }
  }
  assert_true(all.contains("native moon run tools/e2e.mbtx -- providers"))
}

///|
async test "merge groups select suites across all queued changes" {
  let event = "merge_group"
  assert_eq(
    plan(
      ["apps/network/store.mbt", "apps/network/board.mbt", "docs/testing.md"],
      event~,
    ),
    expected(["smoke"], board=true, storage=true),
  )
  ignore(plan([], event~, invalid=true))
}

///|
async test "guest startup failures, lost serial and cancellation release the machine and media" {
  @async.with_timeout(10000, () => {
    @async.with_task_group(group => {
      let mut media = ""
      let failed = try {
        @lab.isolated((boot, dir) => {
          media = dir
          @fs.write_text(dir + "/disk", "temporary")
          ignore(@lab.launch(boot, dir + "/missing", []).finish())
        })
        false
      } catch {
        _ => true
      }
      assert_true(failed && !media.is_empty())
      assert_false(@fs.exists(media))
      let vm = @lab.launch(group, "sh", [
        "-c", "printf 'boot diagnostic'; exec sleep 30 >&-",
      ])
      assert_eq(vm.child.stdout.text.read_all(), "boot diagnostic")
      assert_true(@async.with_timeout_opt(100, () => vm.finish()) is None)
      vm.stop()
      assert_eq(vm.child.try_wait(), Some(-9))
      let silent = @lab.launch(group, "sleep", ["30"])
      let error = try {
        ignore(silent.finish(timeout=250))
        ""
      } catch {
        err => err.to_string()
      }
      assert_true(error.contains("guest deadline exceeded"))
      assert_eq(silent.child.try_wait(), Some(-9))
    })
  })
}
