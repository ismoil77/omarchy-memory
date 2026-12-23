import QtQuick
import qs.Commons
import "Contrast.js" as Contrast

// A small switch of a few choices side by side, one picked, e.g. what the bar
// shows: "8.9G | 22.1G | 71%". Every segment is as wide as its own `sample` (or
// the switch's, or its label if that is wider) with the same room on both sides,
// so the gaps are even and a label that ticks moves nothing; the picked one changes
// colour only. `options`: [{ key, text, sample }]; `picked(key)` when one is chosen.
Rectangle {
  id: seg

  required property QtObject look
  property var options: []
  property string current: ""
  property string sample: ""
  signal picked(string key)

  function cellOf(option) {
    return Math.ceil(Math.max(fm.advanceWidth(String(option.sample || sample || "0")), fm.advanceWidth(String(option.text)))) + Style.space(16)
  }

  implicitWidth: options.reduce(function(sum, o) { return sum + cellOf(o) }, 0) + Style.space(4)
  implicitHeight: Math.ceil(fm.height) + Style.space(8)
  radius: height / 2
  color: "transparent"
  border.width: 1
  border.color: Util.alpha(look.ink, 0.25)

  FontMetrics { id: fm; font.family: seg.look.fontFamily; font.pixelSize: seg.look.small; font.bold: true }
  TextMetrics { id: digit; font: fm.font; text: "0" }

  Row {
    anchors.centerIn: parent

    Repeater {
      model: seg.options

      delegate: Rectangle {
        required property var modelData
        readonly property bool on: modelData.key === seg.current
        width: seg.cellOf(modelData)
        height: seg.height - Style.space(4)
        radius: height / 2
        // Not "transparent": fading from black with no alpha flashes dark first (see ActionButton).
        color: on ? seg.look.accentFill : area.containsMouse ? seg.look.surfaceHover : Util.alpha(seg.look.surfaceHover, 0)

        Behavior on color { ColorAnimation { duration: 120 } }

        Text {
          anchors.horizontalCenter: parent.horizontalCenter
          // The digits' own middle on the pill's, not the line's: a line has more room above.
          y: Math.round((parent.height + digit.tightBoundingRect.height) / 2 - baselineOffset)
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
