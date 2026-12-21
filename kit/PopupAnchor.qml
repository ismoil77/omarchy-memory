import QtQuick
import Quickshell

// Where the popup hangs from, frozen while it is open. The shell centres a
// popup on its anchor's live place and width, and those change whenever this
// widget's label or a neighbour on the bar changes width: the open popup would
// jump. This copies the button's place when the popup opens and keeps it until
// the next opening (also while it fades out).
//
//   Kit.PopupAnchor { id: popupAnchor; target: button; open: root.opened }
//   KeyboardPanel { anchorItem: popupAnchor; ... }
Item {
  id: anchor

  required property Item target
  property bool open: false

  parent: target && target.QsWindow.window ? target.QsWindow.window.contentItem : null
  enabled: false
  visible: false

  function freeze() {
    var win = target ? target.QsWindow.window : null
    if (!win || !win.contentItem) return
    var at = target.mapToItem(win.contentItem, 0, 0)
    x = at.x
    y = at.y
    width = target.width
    height = target.height
  }

  onOpenChanged: if (open) freeze()
  onParentChanged: freeze()
  Component.onCompleted: freeze()
}
