## The loading boundary's conformance suite
## (`isonim/testing/loading_boundary_conformance`) run against
## `AndroidRenderer` and its `Loading` (`isonim_android/loading`).
##
## The suite is IsoNim's own, written once over the renderer operations
## (`createElement`, `setTextContent`, `appendChild`, `insertBefore`,
## `removeChild`); this file only names the Android renderer, its `Loading`
## and how to read the text a view shows: `treeTextContent`, the view's own
## text and then its descendants', in tree order.
##
## Backend: the host MockJNI shim (`-d:mockJni`, as every suite of
## `just test`). The other backend, `-d:commandBuffer`, only records
## commands for the Kotlin host to replay and keeps no tree to read back,
## and it is built for a device with the Android NDK.
##
## MOCK POLICY (workspace rule: every mock justified in the header).
## MockJNI stands in for the Android runtime, which a host test cannot load:
## it keeps the view tree the JNI calls would build (`viewTree`), so the
## suite reads what Android would show. The renderer, its `Loading`, the
## async value, the reactive core and the boundaries are the real ones. The
## suite's service is a stream answered by timers on the nim-everywhere
## clock, driven by `FakeAsyncContext`, so the test chooses when each value
## answers; nothing sleeps.

import isonim/testing/loading_boundary_conformance
import isonim_android/[renderer, loading]

loadingBoundaryConformance("Android", AndroidRenderer(), Loading,
  proc(node: AndroidElement): string = AndroidRenderer().treeTextContent(node))
