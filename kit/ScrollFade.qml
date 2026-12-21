import QtQuick
import qs.Commons
import qs.Commons as Commons

// Soft edges for a scrolling popup: content fades into the popup's background
// at the top once it is scrolled, and at the bottom while more is below,
// instead of being cut off by a hard line. Put it over the Flickable, as its
// sibling, filling the same area: `anchors.fill: flick; flick: flick`.
Item {
  id: fade

  required property Flickable flick
  property real size: Style.space(28)
  // The popup's own background, translucency included, so the edge matches it.
  property color color: Commons.Color.popups.background

  // How far each edge has something hidden behind it, 0..1: no fade at rest.
  readonly property real above: flick ? Math.max(0, Math.min(1, flick.contentY / size)) : 0
  readonly property real below: flick ? Math.max(0, Math.min(1, (flick.contentHeight - flick.height - flick.contentY) / size)) : 0

  enabled: false // never takes the pointer

  Rectangle {
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.top: parent.top
    height: fade.size
    opacity: fade.above
    visible: opacity > 0
    gradient: Gradient {
      GradientStop { position: 0; color: fade.color }
      GradientStop { position: 1; color: Qt.rgba(fade.color.r, fade.color.g, fade.color.b, 0) }
    }
  }

  Rectangle {
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.bottom: parent.bottom
    height: fade.size
    opacity: fade.below
    visible: opacity > 0
    gradient: Gradient {
      GradientStop { position: 0; color: Qt.rgba(fade.color.r, fade.color.g, fade.color.b, 0) }
      GradientStop { position: 1; color: fade.color }
    }
  }
}
