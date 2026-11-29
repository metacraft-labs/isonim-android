## Reprobuild project file for isonim-android.
##
## **Typed-Cross-Project-Deps rollout — CONSUMER (single sibling).**
## ``isonim-android`` is the Android renderer for IsoNim: a
## ``RendererBackend`` implementation (``nim-lib/src/isonim_android/``) that
## drives a real Android view tree over JNI, plus a MockJNI shim
## (``isonim_android/testing/mock_jni``) that lets the whole renderer run
## HEADLESS on the host for the unit corpus. Its one in-scope workspace
## build dependency is the IsoNim core (``import isonim/core/...`` /
## ``isonim/theming/theme`` / ``isonim/testing/mock_dom`` /
## ``isonim/components/...``), so it is NOT a leaf — it is an SC-11
## develop-mode CONSUMER of the ``isonim`` project.
##
## A Mode 1 / Mode 3 hybrid (per
## ``reprobuild-specs/Three-Mode-Convention-System.md``) modelled on the
## canonical Nim-consumer recipe ``nim-agent-harbor/repro.nim``
## (single-sibling consumer) and the sibling isonim-renderer recipe
## ``isonim/repro.nim`` this repo consumes:
##
## * Declares the toolchain floor via ``uses:`` (``nim`` + the native C
##   compiler: ``clang`` on Darwin, ``gcc`` elsewhere) plus the
##   ONE sibling ``uses: "isonim"`` edge. Mirrors the nimble file's
##   ``requires "nim >= 2.0.0"`` + ``requires "isonim >= 0.1.0"``.
## * ``uses: "isonim"`` is the SC-11 develop-mode consumption of the
##   ``isonim`` project's exported ``library isonim`` (see
##   ``../isonim/repro.nim`` line "Declares ``library isonim``" — the
##   exported path is ``src``). Reprobuild builds ``isonim`` from source and
##   threads its ``src`` root onto THIS repo's ``nim c --path``, so the
##   tests' ``import isonim/...`` resolve WITHOUT a hardcoded ``../isonim/src``
##   and WITHOUT direnv. (Mirrors the repo's own ``nim.cfg`` /
##   ``nim-lib/nim.cfg`` ``--path:../isonim/src``, now expressed as the typed
##   sibling edge.)
## * Emits, per test file under ``tests/``, a BUILD edge
##   (``buildNimUnittest.build``) that compiles ``build/test-bin/<stem>`` and
##   an EXECUTE edge (``edge.testBinary.run``) that runs it — the two-edge
##   test template from ``reprobuild-specs/Package-Model.md`` §"The test
##   template". BUILD halves collect into ``test-builds``; EXECUTE halves
##   into ``test`` so ``repro build test`` / ``repro test`` materialise the
##   runnable closure (each execute edge transitively depends on its build
##   edge).
##
## **Module search path.** The importable renderer tree lives under
## ``nim-lib/src`` (NOT ``src`` — ``src/`` is an empty scaffold; the code is
## under ``nim-lib/src/isonim_android/``). The repo's ``Justfile`` ``test``
## recipe passes ``--path:nim-lib/src`` and its ``nim-lib/nim.cfg`` adds
## ``--path:../isonim/src``. So each BUILD edge passes
## ``paths = @["nim-lib/src"]`` (the repo's own module root) and the
## ``isonim`` ``src`` root arrives via the ``uses: "isonim"`` edge — no
## ``../isonim/src`` is hardcoded. ``nim-lib/src`` is added to
## ``extraInputs`` so the whole renderer tree is a declared input of every
## compile.
##
## **Compile define — ``-d:mockJni``.** Every test drives the renderer
## through the MockJNI shim, and ``isonim_android/jni_callbacks`` refuses to
## compile without a backend selector (``{.error: "Compile with -d:mockJni
## (testing) or -d:commandBuffer (Android)".}``). The repo's ``test`` /
## ``demo-*`` recipes all pass ``-d:mockJni`` (host / headless mode). The
## engine build does not read the ``Justfile``, so each BUILD edge passes
## ``-d:mockJni`` explicitly via ``defines:`` to reproduce the repo's own
## host compile. No ``--mm`` is threaded: the repo's ``test`` recipe uses
## ``nim c -r`` with the compiler default MM (the ``--mm:orc`` in the repo
## appears only on the Android ``.so`` cross-compile recipes, not the host
## test recipe), matching ``isonim``'s own test edges which also use the
## default MM.
##
## **nim-everywhere IS needed by the test corpus, and ``uses: "isonim"``
## does not supply it.** ``tests/test_scheduler.nim`` and
## ``tests/test_loading_fallback.nim`` ``import nim_everywhere`` directly, and
## every test that imports ``isonim/core/*`` reaches it transitively
## (``isonim/core/platform`` imports ``nim_everywhere/platform``). The
## ``uses: "isonim"`` edge threads only the ``src`` roots of the libraries
## ``isonim`` itself exports (``library isonim``), not the roots of isonim's
## own ``uses:`` producers, so this recipe declares ``uses:
## "nim-everywhere"`` itself, as ``isonim-gpui/repro.nim`` does. Without it
## the compiles would find nim-everywhere only through the repo's root
## ``nim.cfg`` (``--path:"../nim-everywhere/src"``, read by Nim for every
## module under the checkout): a hardcoded sibling path, not a declared
## input. ``../nim-faststreams`` and
## ``../nim-stew``, also listed in the root ``nim.cfg``, are needed only by
## the Android ``.so`` cross-compile / ``demo-*`` recipes and are not
## modelled here.
##
## **Per-test platform gating.** Every ``tests/test_*.nim`` file is a plain
## ``import unittest`` host suite driving the renderer through the MockJNI
## shim. NONE carries a ``{.error.}`` module guard, an OS-only ``import``, or
## a ``when defined(<os>): quit`` head-guard — the whole corpus is
## portable-and-runnable on this Linux host (and on macOS, the repo's Tier-1
## host). ``just test`` compiles and runs every listed file with
## ``-d:mockJni`` + ``--path:nim-lib/src``, the ``isonim`` and
## ``nim-everywhere`` roots coming from the root ``nim.cfg``; the repro
## edges get the same roots from the two ``uses:`` edges (see above). So
## there are no ``when defined(...)`` extraction gates: a single
## unconditional test list, every edge unconditionally in the graph. (The
## repo's nimble ``test`` task only ``nim c -r``s ``test_stub`` as the
## Tier-1 smoke point, but the full ``tests/*`` corpus is the real
## host-runnable suite — the ``.gitignore`` lists every compiled test binary,
## confirming each is compiled+run in the repo's own workflow. The
## Tier-2/Tier-3 Robolectric / instrumented / Espresso / Paparazzi suites
## are Gradle+device suites, not Nim ``unittest`` files, and are out of scope
## for the ``nim.c`` test template.)
##
## **Tool provisioning.** ``defaultToolProvisioning "path"`` matches the
## canonical recipes: the nix dev shell puts ``nim`` + ``gcc`` on ``PATH``,
## so the weak-local PATH resolver is the right default. Without it
## ``repro build`` refuses to run with "typed tool provisioning is required
## for uses declarations".

import repro_project_dsl
import repro_dsl_stdlib/foreign_env

# ``ct_test_nim_unittest`` supplies the ``buildNimUnittest.build(...)``
# typed-tool used by every test BUILD edge and the ``edge.testBinary.run(...)``
# UFCS dispatch for the EXECUTE edges. It re-exports ``repro_project_dsl`` so
# the import order is unimportant. Like the leaf recipes, this file does NOT
# import ``ct_test_runner_install`` (engine-coupled, reprobuild-internal): the
# execute edges route through the engine's default direct-binary runner (run
# the binary, key on exit status), which is exactly the exit-0 verification
# this corpus needs — Nim ``unittest`` prints per-suite results and exits
# non-zero on failure.
import ct_test_nim_unittest

type
  AndroidTestSpec = object
    ## One entry per test file. ``source`` is the repo-relative ``.nim``
    ## path; ``binary`` is the ``build/test-bin/<stem>`` output, written
    ## without the host's executable suffix (``emitTestPair`` appends
    ## ``testBinaryExt``).
    source: string
    binary: string

# The test binary's file extension on the host the graph is built for.
# ``nim c --out:build/test-bin/<stem>`` writes ``<stem>.exe`` on Windows, and
# ``buildNimUnittest.build`` declares that ``.exe`` as the compile edge's
# output, but it hands the ``binary`` it was given UNCHANGED to the typed
# ``testBinary`` that ``edge.testBinary.run`` executes; its contract is that
# the caller names the runnable file. Passing ``<stem>`` therefore made every
# Windows execute edge launch a file that does not exist. With the suffix in
# the path given to ``buildNimUnittest.build``, the compile output, the typed
# binary and the executed path are the same file, and ``buildNimUnittest``
# does not append a second ``.exe``.
const testBinaryExt = when defined(windows): ".exe" else: ""

# The corpus — one entry per ``tests/test_*.nim`` host suite. Every entry
# compiles + runs to exit 0 on this Linux host (see the module docstring's
# platform-gating note), so there is a single unconditional list — no per-OS
# partition. Two ``tests/test_*.nim`` files are deliberately not listed:
# ``test_nimcache_is_worktree_local`` and ``test_just_test_runs_every_suite``
# check the checkout's tooling (``config.nims``, the ``Justfile``) by running
# ``nim dump`` / ``just`` themselves, not the renderer. ``just test``
# (``tests/run_suites.nim``) runs them with the rest of the corpus.
# ``test_no_legacy_isonim_apis`` is not listed either, for the same reason:
# it reads the checkout's own sources, not the renderer.
const androidTestSpecs: seq[AndroidTestSpec] = @[
  AndroidTestSpec(source: "tests/test_stub.nim",
    binary: "build/test-bin/test_stub"),
  AndroidTestSpec(source: "tests/test_jni_bridge.nim",
    binary: "build/test-bin/test_jni_bridge"),
  AndroidTestSpec(source: "tests/test_renderer.nim",
    binary: "build/test-bin/test_renderer"),
  AndroidTestSpec(source: "tests/test_scheduler.nim",
    binary: "build/test-bin/test_scheduler"),
  AndroidTestSpec(source: "tests/test_material.nim",
    binary: "build/test-bin/test_material"),
  AndroidTestSpec(source: "tests/test_scrollview.nim",
    binary: "build/test-bin/test_scrollview"),
  AndroidTestSpec(source: "tests/test_textcontrols.nim",
    binary: "build/test-bin/test_textcontrols"),
  AndroidTestSpec(source: "tests/test_selectioncontrols.nim",
    binary: "build/test-bin/test_selectioncontrols"),
  AndroidTestSpec(source: "tests/test_dialogs.nim",
    binary: "build/test-bin/test_dialogs"),
  AndroidTestSpec(source: "tests/test_navigation.nim",
    binary: "build/test-bin/test_navigation"),
  AndroidTestSpec(source: "tests/test_progress.nim",
    binary: "build/test-bin/test_progress"),
  AndroidTestSpec(source: "tests/test_media.nim",
    binary: "build/test-bin/test_media"),
  AndroidTestSpec(source: "tests/test_accessibility.nim",
    binary: "build/test-bin/test_accessibility"),
  AndroidTestSpec(source: "tests/test_theme_android.nim",
    binary: "build/test-bin/test_theme_android"),
  AndroidTestSpec(source: "tests/test_cross_renderer.nim",
    binary: "build/test-bin/test_cross_renderer"),
  AndroidTestSpec(source: "tests/test_loading_boundary_conformance.nim",
    binary: "build/test-bin/test_loading_boundary_conformance"),
  AndroidTestSpec(source: "tests/test_loading_fallback.nim",
    binary: "build/test-bin/test_loading_fallback"),
]

package isonim_android:
  # ``repro exec`` (and so CI's ``dev-exec just build`` / ``just test`` in
  # ci-reprobuild.yml) runs inside the flake's dev shell, which is where
  # ``just`` comes from. Without it the environment had ``nim`` and the C
  # compiler from ``uses:`` but no ``just``. Same activation as
  # ``isonim-gpui/repro.nim`` and ``isonim-freya/repro.nim``.
  devEnv:
    when not defined(windows):
      useFlakeDevShell()

  defaultToolProvisioning "path"

  uses:
    # Toolchain floor — the PATH-resolvable binaries the build needs. ``nim``
    # compiles every test binary (the ``buildNimUnittest.build`` edges below,
    # matching the nimble file's ``requires "nim >= 2.0.0"``). Native Nim
    # selects Clang on Darwin and GCC elsewhere; declare that actual backend
    # so its identity and executable directory reach each compile action.
    "nim >=2.0"
    when defined(macosx):
      "clang"
    else:
      "gcc >=12"
    # ``just`` runs CI's ``just build`` / ``just test`` cross-checks
    # (ci-reprobuild.yml's ``dev-exec just ...`` steps, under ``repro exec``).
    # On Linux and macOS the flake dev shell supplies it, but ``devEnv:``
    # activates that shell only off Windows, so on Windows nothing did and
    # those steps failed with "The term 'just' is not recognized". Declaring
    # it for every OS keeps one toolchain list: path mode takes ``just``
    # from the caller's PATH and realizes the package's release archive
    # only when it is absent there; where the flake shell is active, its
    # ``just`` still comes first on ``repro exec``'s PATH.
    "just >=1"

    # SC-11 develop-mode sibling edge — the IsoNim core. ``uses: "isonim"``
    # names the ``isonim`` project (its ``repro.nim`` exports ``library
    # isonim`` with the default ``src`` path); reprobuild builds it from
    # source and threads its ``src`` root onto this repo's ``nim c --path``,
    # so the tests' ``import isonim/...`` resolve from source — no hardcoded
    # ``../isonim/src``, no direnv. Matches the nimble file's
    # ``requires "isonim >= 0.1.0"`` and the repo's ``nim-lib/nim.cfg``
    # ``--path:../isonim/src``.
    uses: "isonim"

    # The nim-everywhere sibling. ``tests/test_scheduler.nim`` and
    # ``tests/test_loading_fallback.nim`` import ``nim_everywhere``, and
    # ``isonim/core/platform`` imports ``nim_everywhere/platform``, so every
    # test that reaches the reactive core needs its ``src`` root. The
    # ``uses: "isonim"`` edge passes only isonim's own exported roots, so it
    # is declared here, as isonim-gpui declares it.
    uses: "nim-everywhere"

  build:
    # Two-edge test template (Package-Model.md §"The test template"): one
    # compile BUILD edge + one EXECUTE edge per test file. BUILD halves
    # collect into ``test-builds`` (compile verification); EXECUTE halves
    # collect into ``test`` so ``repro test`` / ``repro build test``
    # materialise the runnable closure (each execute edge transitively
    # depends on its build edge).
    #
    # ``paths = @["nim-lib/src"]`` supplies ``--path:nim-lib/src`` (the
    # renderer's own module root — the repo's ``Justfile`` ``test`` recipe
    # passes it; the ``isonim`` ``src`` root arrives via the ``uses:``
    # edge). ``defines = @["mockJni"]`` supplies ``-d:mockJni`` (the
    # host/headless backend selector ``isonim_android/jni_callbacks``
    # requires). ``nim-lib/src`` is an ``extraInput`` so the whole renderer
    # tree is a declared input of every compile.
    var testBuildActions: seq[BuildActionDef] = @[]
    var testExecuteActions: seq[BuildActionDef] = @[]

    proc emitTestPair(source, binary: string;
                      buildActions, executeActions: var seq[BuildActionDef]) =
      var lastSlash = -1
      for i in 0 ..< binary.len:
        if binary[i] == '/' or binary[i] == '\\':
          lastSlash = i
      let stem =
        if lastSlash >= 0: binary[lastSlash + 1 .. ^1]
        else: binary
      # ``stem`` is taken from the suffix-less ``binary`` so the action ids
      # are the same on every host; only the file path gains ``.exe``.
      let edge = buildNimUnittest.build(
        source = source,
        binary = binary & testBinaryExt,
        defines = @["mockJni"],
        paths = @["nim-lib/src"],
        extraInputs = @["nim-lib/src"],
        actionId = "isonim_android.test_build." & stem)
      buildActions.add(edge.action)
      # ``registerImplicitName = false``: the BUILD edge already owns the
      # binary basename as the implicit target name; the explicit
      # ``actionId`` is the execute edge's selector (two-edge shape).
      let executeEdge = edge.testBinary.run(
        actionId = "isonim_android.test_execute." & stem,
        registerImplicitName = false)
      executeActions.add(executeEdge)

    for spec in androidTestSpecs:
      emitTestPair(spec.source, spec.binary,
        testBuildActions, testExecuteActions)

    discard collect("test", testExecuteActions)
    discard collect("test-builds", testBuildActions)
