## The main-thread scheduler: batches, order, pause and resume, and a
## callback posted by a timer.
##
## Fake time is nim-everywhere's `FakeAsyncContext` (driven with
## `advance` and `runPending`), as in every IsoNim test that waits; nothing
## sleeps. No other stand-in: the scheduler is the real one.

import unittest
import nim_everywhere
import isonim_android/scheduler

suite "M3 - Scheduler":
  setup:
    resetScheduler()

  test "scheduler batch":
    var count = 0
    var updates: seq[proc()] = @[]
    for i in 0..<10:
      updates.add(proc() = inc count)
    scheduleBatch(updates)
    let flushed = flushPending()
    check flushed == 10
    check count == 10

  test "scheduler single":
    var ran = false
    scheduleOnMainThread(proc() = ran = true)
    let flushed = flushPending()
    check flushed == 1
    check ran == true

  test "scheduler pause/resume":
    pauseScheduler()
    check isPaused() == true
    resumeScheduler()
    check isPaused() == false

  test "scheduler with a timer on fake time":
    # Time is IsoNim's `FakeAsyncContext` over the nim-everywhere clock, the
    # same fake time the reactive core's async values run on.
    let ctx = newFakeAsyncContext()
    ctx.install()
    defer: ctx.uninstall()
    var timerFired = false
    var schedulerRan = false
    discard scheduleAt(1000, proc() =
      timerFired = true
      scheduleOnMainThread(proc() = schedulerRan = true)
    )
    ctx.advance(999)
    ctx.runPending()
    check timerFired == false
    check flushPending() == 0
    ctx.advance(1)
    ctx.runPending()
    check timerFired == true
    let flushed = flushPending()
    check flushed == 1
    check schedulerRan == true

  test "scheduler reset":
    scheduleOnMainThread(proc() = discard)
    scheduleOnMainThread(proc() = discard)
    resetScheduler()
    let flushed = flushPending()
    check flushed == 0

  test "scheduler order":
    var order: seq[string] = @[]
    scheduleOnMainThread(proc() = order.add("A"))
    scheduleOnMainThread(proc() = order.add("B"))
    scheduleOnMainThread(proc() = order.add("C"))
    discard flushPending()
    check order == @["A", "B", "C"]

  test "flushPending does nothing when paused":
    var ran = false
    scheduleOnMainThread(proc() = ran = true)
    pauseScheduler()
    let flushed = flushPending()
    check flushed == 0
    check ran == false
    # Resume and flush should work
    resumeScheduler()
    let flushed2 = flushPending()
    check flushed2 == 1
    check ran == true
