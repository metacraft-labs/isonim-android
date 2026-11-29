## What the Android `Loading` (`isonim_android/loading`) does to the view
## tree, and the JNI calls it makes for that, while it shows its fallback.
##
## The conformance suite (`test_loading_boundary_conformance.nim`) reads
## only the text a tree shows. The Kotlin host replays JNI calls, not
## text, so this file checks what the suite cannot see:
##
## - the fallback's view sits in the boundary's place among its siblings,
##   and the content's view takes that place with exactly one
##   `insertBefore` and one `removeChild`, the calls the host replays;
## - the content's views are built once: when a read under them waits
##   again, the fallback comes back, and then the same view handles do,
##   with nothing created again;
## - a fallback that has been taken out writes nothing more (its bindings
##   end with it), and the view it showed is detached.
##
## MOCK POLICY (workspace rule: every mock justified in the header).
## MockJNI (`-d:mockJni`) stands in for the Android runtime, which a host
## test cannot load: it keeps the view tree the JNI calls build
## (`viewTree`) and the calls themselves (`callLog`), and those are what
## these tests assert on. The service is a stand-in that keeps each
## question's answer sink until the test answers it, so the test decides
## when a value arrives. Time is `FakeAsyncContext`; nothing sleeps. The
## renderer, its `Loading`, the async value, the reactive core and the
## boundaries are the real ones.

import std/[tables, unittest]

import nim_everywhere
import nim_everywhere/async_compat

import isonim/core/[signals, owner, computation]
import isonim/services/[async_value, callbacks]
import isonim/dsl/components

import isonim_android/[renderer, loading]
import isonim_android/testing/mock_jni

type
  HeldService = ref object
    ## Keeps each question's sink; `answer` settles it.
    sinks: Table[string, AnswerSink[string]]

proc ask(svc: HeldService; input: proc(): string): AsyncValue[string] =
  createAsyncFromCallback[string, string](input,
    proc(question: string; sink: AnswerSink[string]): Uninstall =
      svc.sinks[question] = sink
      result = proc() = discard)

proc answer(svc: HeldService; question, text: string) =
  svc.sinks[question].answer(text)

proc step(ctx: FakeAsyncContext; ms = 1) =
  ## Lets the answer through: it is shown one future step after `answer`.
  for _ in 0 ..< ms:
    ctx.advance(1)
    ctx.runPending()
    drainPlatformCallbacks()
    ctx.runPending()

let r = AndroidRenderer()

proc label(text: string): AndroidElement =
  result = r.createElement("span")
  r.setTextContent(result, text)

proc bound(read: proc(): string): AndroidElement =
  ## A view whose text follows `read`, as a View's text binding does.
  let node = r.createElement("span")
  createRenderEffect proc() =
    r.setTextContent(node, read())
  node

proc children(node: AndroidElement): seq[AndroidElement] =
  viewTree[node].children

proc callsOn(parent: AndroidElement; since: int): seq[JniCall] =
  ## The tree calls made on `parent` from `callLog[since]` on.
  for i in since ..< callLog.len:
    let c = callLog[i]
    if c.kind in {jckAppendChild, jckInsertBefore, jckRemoveChild} and
        c.parentHandle == parent:
      result.add c

suite "Android Loading: the fallback in the view tree":
  setup:
    resetRenderer()
    let ctx = newFakeAsyncContext()
    ctx.install()

  teardown:
    ctx.uninstall()

  test "the fallback takes the boundary's place; the content replaces it there":
    let svc = HeldService()
    let av = svc.ask(proc(): string = "page")
    let parent = r.createElement("div")
    var left, right, fallbackView, contentView: AndroidElement
    var disposeRoot: proc()
    createRoot proc(d: proc()) =
      disposeRoot = d
      left = label("<")
      r.appendChild(parent, left)
      r.Loading(parent,
        proc(): AndroidElement =
          contentView = bound(proc(): string = av.read)
          contentView,
        proc(): AndroidElement =
          fallbackView = r.createElement("spinner")
          fallbackView)
      right = label(">")
      r.appendChild(parent, right)
    # The spinner is Android's progress view, between the two siblings.
    check viewTree[fallbackView].tag == "CircularProgress"
    check parent.children == @[left, fallbackView, right]
    check viewTree[fallbackView].parent == parent
    let before = callLog.len
    svc.answer("page", "the page")
    ctx.step()
    check parent.children == @[left, contentView, right]
    check viewTree[contentView].text == "the page"
    check viewTree[fallbackView].parent == 0
    # Exactly the two calls the host replays for the swap, in this order.
    let calls = parent.callsOn(before)
    check calls.len == 2
    check calls[0].kind == jckInsertBefore
    check calls[0].childHandle == contentView
    check calls[0].refHandle == fallbackView
    check calls[1].kind == jckRemoveChild
    check calls[1].childHandle == fallbackView
    disposeRoot()
    av.dispose()

  test "the content's views come back, not rebuilt, after a second wait":
    let svc = HeldService()
    let first = svc.ask(proc(): string = "first")
    let second = svc.ask(proc(): string = "second")
    let useSecond = createSignal(false)
    let parent = r.createElement("div")
    var bodies, fallbacks = 0
    var box, text: AndroidElement
    var disposeRoot: proc()
    createRoot proc(d: proc()) =
      disposeRoot = d
      r.Loading(parent,
        proc(): AndroidElement =
          inc bodies
          box = r.createElement("section")
          text = bound(proc(): string =
            if useSecond.val: second.read() else: first.read())
          r.appendChild(box, text)
          box,
        proc(): AndroidElement =
          inc fallbacks
          label("loading"))
    svc.answer("first", "one")
    ctx.step()
    check parent.children == @[box]
    check r.treeTextContent(parent) == "one"
    let created = nextHandle
    # The text now reads a value with no answer: the fallback comes back.
    useSecond.val = true
    check fallbacks == 2
    check parent.children.len == 1
    check parent.children[0] != box
    check r.treeTextContent(parent) == "loading"
    # The content was kept alive behind the fallback, with its child.
    check viewTree[box].children == @[text]
    svc.answer("second", "two")
    ctx.step()
    check parent.children == @[box]
    check viewTree[box].children == @[text]
    check r.treeTextContent(parent) == "two"
    check bodies == 1
    # Only the second fallback's view was created after the first answer.
    check nextHandle == created + 1
    disposeRoot()
    first.dispose()
    second.dispose()

  test "a fallback taken out writes nothing more":
    let svc = HeldService()
    let av = svc.ask(proc(): string = "page")
    let message = createSignal("loading")
    let parent = r.createElement("div")
    var fallbackView: AndroidElement
    var disposeRoot: proc()
    createRoot proc(d: proc()) =
      disposeRoot = d
      r.Loading(parent,
        proc(): AndroidElement = bound(proc(): string = av.read),
        proc(): AndroidElement =
          fallbackView = bound(proc(): string = message.val)
          fallbackView)
    message.val = "still loading"
    check viewTree[fallbackView].text == "still loading"
    svc.answer("page", "the page")
    ctx.step()
    check r.treeTextContent(parent) == "the page"
    let before = callLog.len
    message.val = "too late"
    for i in before ..< callLog.len:
      check callLog[i].handle != fallbackView
    check viewTree[fallbackView].text == "still loading"
    check viewTree[fallbackView].parent == 0
    disposeRoot()
    av.dispose()
