import QtQuick
import qs.Commons

// The top of every popup in the family: a glyph in a square tinted with the
// state, the widget's NAME, one big figure, what is going on in words, and a
// status chip. `tone`/`toneText` are a level's graphic and text colours.
// `sayBeside`: the words sit on the figure's line, after it, when they fit
// there; otherwise (or by default) they run below, the whole width.
// `trailing`: small controls (a Segmented) at the right end of the figure's
// line, under the chip; the figure and the words beside it leave them room.
Item {
  id: header

  required property QtObject look
  property string glyph: ""
  property string name: ""
  property string value: ""
  property string say: ""
  property color sayColor: look.dim
  property bool sayBeside: false
  // A short figure on the big figure's line, right after it ("2h 13m", "21 of 31 GB"):
  // what the figure needs to be read. Always there when set; the sentence then runs below.
  property string aside: ""
  readonly property bool sayIsBeside: sayInline.visible
  property string chip: ""
  property alias trailing: trailingRow.data
  readonly property real trailingRoom: trailingRow.children.length > 0 ? trailingRow.implicitWidth + Style.space(10) : 0
  property color tone: look.accentFill
  property color toneText: look.accentText

  implicitHeight: Math.max(mark.height, labels.implicitHeight)

  Rectangle {
    id: mark
    // As tall as the NAME and the figure together, so the mark and the text
    // read as one block; even, so the glyph's centre falls on a whole pixel.
    readonly property real block: nameText.implicitHeight + labels.spacing + (valueRow.visible ? valueRow.height : 0)
    width: 2 * Math.round(Math.max(header.look.hero * 1.75, block) / 2)
    height: width
    radius: Math.round(width * 0.27)
    color: Util.alpha(header.tone, 0.15)
    border.width: 1.5
    border.color: Util.alpha(header.tone, 0.45)
    anchors.left: parent.left
    anchors.top: labels.top

    Behavior on color { ColorAnimation { duration: header.look.fade } }

    Glyph {
      anchors.fill: parent
      text: header.glyph
      color: header.toneText
      fontFamily: header.look.fontFamily
      pixelSize: 2 * Math.round(mark.width * 0.52 / 2)
    }
  }

  Column {
    id: labels
    anchors.left: mark.right
    anchors.leftMargin: Style.space(12)
    anchors.right: parent.right
    anchors.top: parent.top
    spacing: Style.space(1)

    // The chip sits beside the name and the figure only: the sentence below
    // runs under it, the whole width.
    readonly property real besideChip: width - (chipItem.visible ? chipItem.width + Style.space(8) : 0)

    Text {
      id: nameText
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
      id: valueRow
      visible: header.value !== ""
      width: parent.width
      height: valueText.height

      // Beside the figure only when the whole sentence fits there, with two
      // characters to spare so a figure growing by one does not flip it. It sits on
      // the figure's baseline, below the chip, so it may run under the chip.
      readonly property bool fits: header.sayBeside && header.say !== "" && header.aside === ""
          && valueText.contentWidth + Style.space(10) + sayInline.implicitWidth + header.look.small * 2 + header.trailingRoom <= width

      Text {
        id: valueText
        width: header.trailingRoom > 0 ? header.width - mark.width - Style.space(12) - header.trailingRoom : labels.besideChip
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
        id: asideInline
        visible: header.aside !== ""
        x: valueText.contentWidth + Style.space(10)
        width: Math.max(0, valueText.width - x)
        anchors.baseline: valueText.baseline
        textFormat: Text.PlainText
        text: header.aside
        color: header.look.dim
        font.family: header.look.fontFamily
        font.pixelSize: header.look.body
        font.features: { "tnum": 1 }
        elide: Text.ElideRight
      }

      Row {
        id: trailingRow
        anchors.right: parent.right
        anchors.verticalCenter: valueText.verticalCenter
        spacing: Style.space(6)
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
