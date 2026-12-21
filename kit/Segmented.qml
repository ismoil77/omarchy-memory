import QtQuick
import qs.Commons
import "Contrast.js" as Contrast

// A small switch of a few choices side by side, one picked, e.g. what the bar
// shows: "8.9G | 22.1G | 71%". Every segment is as wide as `sample` (or its
// widest label), so a label that ticks moves nothing; the picked one changes
// colour only. `options`: [{ key, text }]; `picked(key)` when one is chosen.
Rectangle {
  id: seg

  required property QtObject look
  property var options: []
  property string current: ""
  property string sample: ""
  signal picked(string key)

  readonly property real cell: {
    var w = fm.advanceWidth(sample !== "" ? sample : "0")
    for (var i = 0; i < options.length; i++) w = Math.max(w, fm.advanceWidth(String(options[i].text)))
    return Math.ceil(w) + Style.space(14)
  }

  implicitWidth: options.length * cell + Style.space(4)
  implicitHeight: Math.ceil(fm.height) + Style.space(8)
  radius: height / 2
  color: "transparent"
  border.width: 1
  border.color: Util.alpha(look.ink, 0.25)

  FontMetrics { id: fm; font.family: seg.look.fontFamily; font.pixelSize: seg.look.small; font.bold: true }

  Row {
    anchors.centerIn: parent

    Repeater {
      model: seg.options

      delegate: Rectangle {
        required property var modelData
        readonly property bool on: modelData.key === seg.current
        width: seg.cell
        height: seg.height - Style.space(4)
        radius: height / 2
        color: on ? seg.look.accentFill : area.containsMouse ? seg.look.surfaceHover : "transparent"

        Behavior on color { ColorAnimation { duration: 120 } }

        Text {
          anchors.centerIn: parent
          textFormat: Text.PlainText
          text: String(parent.modelData.text)
          color: parent.on ? (Contrast.ensure("#ffffff", String(seg.look.accentFill), 4.5) === "#ffffff" ? "#ffffff" : "#000000") : seg.look.dim
          font.family: seg.look.fontFamily
          font.pixelSize: seg.look.small
          font.bold: true
          font.features: { "tnum": 1 }
        }

        MouseArea {
          id: area
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: seg.picked(parent.modelData.key)
        }
      }
    }
  }
}
