import QtQuick
import qs.Commons

// The top of every popup in the family: a glyph in a square tinted with the
// state, the widget's NAME, one big figure, what is going on in words, and a
// status chip. `tone`/`toneText` are a level's graphic and text colours.
// `sayBeside`: the words sit on the figure's line, after it, when they fit
// there; otherwise (or by default) they run below, the whole width.
Item {
  id: header

  required property QtObject look
  property string glyph: ""
  property string name: ""
  property string value: ""
  property string say: ""
  property color sayColor: look.dim
  property bool sayBeside: false
  readonly property bool sayIsBeside: sayInline.visible
  property string chip: ""
  property color tone: look.accentFill
  property color toneText: look.accentText

  implicitHeight: Math.max(mark.height, labels.implicitHeight)

  Rectangle {
    id: mark
    // Even, so the glyph's centre falls on a whole pixel.
    width: 2 * Math.round(header.look.hero * 1.75 / 2)
    height: width
    radius: Math.round(width * 0.27)
    color: Util.alpha(header.tone, 0.15)
    border.width: 1.5
    border.color: Util.alpha(header.tone, 0.45)
    anchors.left: parent.left
    anchors.verticalCenter: parent.verticalCenter

    Behavior on color { ColorAnimation { duration: header.look.fade } }

    Glyph {
      anchors.fill: parent
      text: header.glyph
      color: header.toneText
      fontFamily: header.look.fontFamily
      pixelSize: 2 * Math.round(header.look.hero / 2)
    }
  }

  Column {
    id: labels
    anchors.left: mark.right
    anchors.leftMargin: Style.space(12)
    anchors.right: parent.right
    anchors.verticalCenter: parent.verticalCenter
    spacing: Style.space(1)

    // The chip sits beside the name and the figure only: the sentence below
    // runs under it, the whole width.
    readonly property real besideChip: width - (chipItem.visible ? chipItem.width + Style.space(8) : 0)

    Text {
      width: parent.besideChip
      textFormat: Text.PlainText
      text: header.name.toUpperCase()
      color: header.look.dim
      font.family: header.look.fontFamily
      font.pixelSize: header.look.small
      font.bold: true
      font.letterSpacing: 1.4
      elide: Text.ElideRight
    }

    Item {
      visible: header.value !== ""
      width: parent.width
      height: valueText.height

      // Beside the figure only when the whole sentence fits there, with two
      // characters to spare so a figure growing by one does not flip it. It sits on
      // the figure's baseline, below the chip, so it may run under the chip.
      readonly property bool fits: header.sayBeside && header.say !== ""
          && valueText.contentWidth + Style.space(10) + sayInline.implicitWidth + header.look.small * 2 <= width

      Text {
        id: valueText
        width: labels.besideChip
        textFormat: Text.PlainText
        text: header.value
        color: header.look.ink
        font.family: header.look.fontFamily
        font.pixelSize: header.look.heroLarge
        font.bold: true
        font.features: { "tnum": 1 }
        elide: Text.ElideRight
      }

      Text {
        id: sayInline
        visible: parent.fits
        x: valueText.contentWidth + Style.space(10)
        anchors.baseline: valueText.baseline
        textFormat: Text.PlainText
        text: header.say
        color: header.sayColor
        font.family: header.look.fontFamily
        font.pixelSize: header.look.small
      }
    }

    Text {
      id: sayBelow
      visible: text !== "" && !sayInline.visible
      width: parent.width
      textFormat: Text.PlainText
      text: header.say
      color: header.sayColor
      font.family: header.look.fontFamily
      font.pixelSize: header.look.small
      wrapMode: Text.WordWrap
    }
  }

  Chip {
    id: chipItem
    look: header.look
    text: header.chip
    tone: header.tone
    toneText: header.toneText
    anchors.right: parent.right
    anchors.top: labels.top
  }
}
