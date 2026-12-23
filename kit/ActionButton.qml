import QtQuick
import qs.Commons
import "Contrast.js" as Contrast

// The family's button. `primary` is the one thing to do: filled with the
// accent; the others are outlined. `selected` marks a picked option;
// `danger` (stop, delete) is outlined in the urgent colour.
Rectangle {
  id: action

  required property QtObject look
  property string text: ""
  property string iconText: ""
  property bool primary: false
  property bool selected: false
  property bool danger: false
  property bool compact: false
  // Other labels this button can show ("Show details" / "Hide details", "9%" / "100%"):
  // it is as wide as the widest, so changing the label moves nothing beside it.
  property var sizeSamples: []
  signal clicked()

  // "Clear" is the hover colour with no alpha, never "transparent" (black with no
  // alpha): a colour animation from black darkens the button for a moment, as if
  // pressed, before the hover colour comes in.
  readonly property color clearFill: Util.alpha(look.surfaceHover, 0)
  readonly property color fillColor: primary ? look.accentFill : selected ? look.ink : clearFill
  readonly property color labelColor: primary || selected
    ? Qt.color(Contrast.ensure("#ffffff", String(fillColor), 4.5) === "#ffffff" ? "#ffffff" : "#000000")
    : danger ? look.badText : look.ink

  // Sizes come from measured text, never from the laid-out row: the label
  // elides to the button's width, so the width must not depend on the label.
  readonly property real iconWidth: iconText !== "" ? Math.ceil(iconMetrics.advanceWidth) + Style.space(6) : 0
  readonly property real pad: Style.space(compact ? 14 : 20)
  readonly property real labelWidth: {
    var w = labelMetrics.advanceWidth
    for (var i = 0; i < sampleRepeater.count; i++) {
      var m = sampleRepeater.itemAt(i)
      if (m) w = Math.max(w, m.advance)
    }
    return Math.ceil(w)
  }
  implicitWidth: iconWidth + labelWidth + pad
  implicitHeight: Math.max(labelMetrics.height, iconMetrics.height) + Style.space(compact ? 4 : 12)

  TextMetrics { id: labelMetrics; text: action.text; font.family: action.look.fontFamily; font.pixelSize: action.look.small; font.bold: true; font.features: { "tnum": 1 } }
  // One measure per sample; Items, not TextMetrics, so a Repeater can hold them.
  Repeater {
    id: sampleRepeater
    model: action.sizeSamples
    delegate: Item {
      required property var modelData
      readonly property real advance: sampleMetrics.advanceWidth
      visible: false
      TextMetrics { id: sampleMetrics; text: String(modelData); font.family: action.look.fontFamily; font.pixelSize: action.look.small; font.bold: true; font.features: { "tnum": 1 } }
    }
  }
  TextMetrics { id: iconMetrics; text: action.iconText || " "; font.family: action.look.fontFamily; font.pixelSize: action.look.body }
  radius: Math.round(Style.space(compact ? 6 : 8))
  color: area.containsMouse && !primary && !selected ? look.surfaceHover : fillColor
  border.width: primary ? 0 : 1.5
  border.color: selected ? look.ink : danger ? look.badText : Util.alpha(look.ink, 0.75)
  opacity: enabled ? (area.pressed ? 0.8 : 1) : 0.45

  Behavior on color { ColorAnimation { duration: 120 } }

  Row {
    id: row
    anchors.centerIn: parent
    spacing: Style.space(6)

    Text {
      visible: action.iconText !== ""
      anchors.verticalCenter: parent.verticalCenter
      textFormat: Text.PlainText
      text: action.iconText
      color: action.labelColor
      font.family: action.look.fontFamily
      font.pixelSize: action.look.body
    }

    Text {
      anchors.verticalCenter: parent.verticalCenter
      textFormat: Text.PlainText
      text: action.text
      color: action.labelColor
      font.family: action.look.fontFamily
      font.pixelSize: action.look.small
      font.bold: true
      font.features: { "tnum": 1 }
      elide: Text.ElideRight
      width: Math.max(0, Math.min(Math.ceil(labelMetrics.advanceWidth), action.width - action.pad - action.iconWidth))
    }
  }

  MouseArea {
    id: area
    anchors.fill: parent
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    onClicked: action.clicked()
  }
}
