import QtQuick

// A size that only grows while it is on screen, and lets go when the popup
// closes. Text that wraps differently as a figure ticks ("2 h 9 min" →
// "2 h 10 min") would add and drop a line every few seconds and shake
// everything below it; held, the line stays until the next opening.
//
//   Kit.Steady { id: held; value: sentence.implicitHeight }
//   Text { id: sentence; height: held.size; wrapMode: Text.WordWrap }
//
// Put it inside the popup: `visible` is false while an ancestor is hidden,
// which is how it knows the popup closed.
Item {
  id: steady
  width: 0
  height: 0

  property real value: 0
  property real size: 0

  function settle() { size = visible ? Math.max(size, value) : value }
  onValueChanged: settle()
  onVisibleChanged: size = value
  Component.onCompleted: size = value
}
