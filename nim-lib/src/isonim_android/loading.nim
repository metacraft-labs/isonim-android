## The loading boundary for `AndroidRenderer`: the renderer's `Loading`
## component, a thin wrapper over `isonim/core/loading`, which holds the
## logic every renderer shares (see its module documentation).
##
## The boundary takes one place among `parent`'s children. It puts the
## fallback's view there while a read under `body` waits for a value, and
## the content's view once the value has arrived. Each swap is an
## `insertBefore` of the new view before the old one, then a `removeChild`
## of the old one (`placeIn`). So the boundary keeps its position among its
## siblings, and the host replays exactly those calls. The content is built
## once and kept alive behind the fallback, so the same views come back.
##
## Imported on its own, so an app that does not use a loading boundary does
## not carry it.

import isonim/core/loading
import isonim_android/renderer

export loading

proc Loading*(r: AndroidRenderer; parent: AndroidElement;
              body: proc(): AndroidElement;
              fallback: proc(): AndroidElement) =
  ## A loading boundary appended to `parent`: shows `fallback` while a read
  ## under `body` waits for a value (an async value's `read` while it is
  ## loading), and `body`'s content otherwise; a new question for an
  ## answer already shown keeps the content. A failure read under it goes
  ## to the enclosing error boundary. Call it under an owner; it ends with
  ## it. Not yet a stable API.
  loadingBoundary(body, fallback, placeIn(r, parent))
