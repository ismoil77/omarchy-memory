import QtQuick
import qs.Commons

// The top of every popup in the family: a glyph in a square tinted with the
// state, the widget's NAME, one big figure, what is going on in words, and a
// status chip. `tone`/`toneText` are a level's graphic and text colours.
// The words stand beside the figure, on its line (two lines at most, one under
// an `aside`); only a sentence too long for that runs below, the whole width.
// `sayBeside: false` is for nothing in this family: STYLE.md forbids it.
// `nameSide`: small controls (a Segmented) right after the NAME, level with the chip.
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
  property bool sayBeside: true
  // A short figure on the big figure's line, right after it ("2h 13m", "21 of 31 GB"):
  // what the figure needs to be read. Always there when set; the sentence goes under it,
  // still beside the figure, when it fits on one line.
  property string aside: ""
  readonly property bool sayIsBeside: valueRow.visible && valueRow.fits
  // Where the words beside the figure start, from the header's top (for tests).
  readonly property real besideTop: labels.y + valueRow.y + beside.y
  property string chip: ""
  property alias trailing: trailingRow.data
  // Small controls on the NAME's line, right after it and level with the chip
  // ("19.3G · 11.7G · 38%" for what the bar shows). The header stays two lines.
  property alias nameSide: nameSideRow.data
  // The NAME, the switch and the chip share one line and one middle. Its height is a
  // switch's in every widget, with one or without: the mark is the same size in all.
  readonly property real topLine: Math.max(Math.ceil(nameMetrics.height) + Style.space(8), nameSideRow.height, chipItem.visible ? chipItem.height : 0)
  readonly property real nameSideRoom: nameSideRow.children.length > 0 ? nameSideRow.implicitWidth + Style.space(10) : 0
  readonly property real trailingRoom: trailingRow.children.length > 0 ? trailingRow.implicitWidth + Style.space(10) : 0
  property color tone: look.accentFill
  property color toneText: look.accentText

  implicitHeight: Math.max(mark.height, labels.implicitHeight)

  Rectangle {
    id: mark
    // As tall as the NAME's line and the figure together, so the mark and the text
    // read as one block; even, so the glyph's centre falls on a whole pixel.
    // From the fonts, not the laid-out Texts: their widths hang on the mark's width.
    readonly property real block: nameLine.height + labels.spacing + Math.ceil(valueMetrics.height)

    FontMetrics { id: nameMetrics; font.family: header.look.fontFamily; font.pixelSize: header.look.small; font.bold: true }
    TextMetrics { id: capital; font: nameMetrics.font; text: "H" }
    FontMetrics { id: valueMetrics; font.family: header.look.fontFamily; font.pixelSize: header.look.heroLarge; font.bold: true }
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
      fit: mark.width / 2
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

    Item {
      id: nameLine
      width: parent.width
      height: header.topLine + Style.space(3)

      Text {
        id: nameText
        // The capitals' own middle on the line's: the letters, not their line box.
        y: Math.round((header.topLine + capital.tightBoundingRect.height) / 2 - baselineOffset)
        width: Math.max(0, labels.besideChip - header.nameSideRoom)
        textFormat: Text.PlainText
        text: header.name.toUpperCase()
        color: header.look.dim
        font.family: header.look.fontFamily
        font.pixelSize: header.look.small
        font.bold: true
        font.letterSpacing: 1.4
        elide: Text.ElideRight
      }

      // Right after the NAME, level with the chip: a small switch (a Segmented).
      Row {
        id: nameSideRow
        x: Math.min(nameText.contentWidth, nameText.width) + Style.space(10)
        y: Math.round((header.topLine - height) / 2)
        spacing: Style.space(6)
      }
    }

    Item {
      id: valueRow
      visible: header.value !== ""
      width: parent.width
      height: Math.max(valueText.height, beside.y + beside.height)

      // Everything that explains the figure stands beside it, on its line: the short
      // `aside` figure and the sentence, stacked to the right of the number and
      // ending on its baseline. No third line under the figure. The sentence moves
      // below only when it would not fit there in two lines (one under an aside),
      // with two characters to spare so a figure growing by one does not flip it.
      readonly property real besideX: valueText.contentWidth + Style.space(12)
      // One line of words sits on the baseline, below the chip, and may run under it.
      // Two lines (a wrapped sentence, or an aside over it) would rise to the chip's
      // height: they start just below the chip instead.
      readonly property real fullWidth: Math.max(0, width - besideX - header.trailingRoom)
      readonly property real chipClear: stacked && chipItem.visible ? chipItem.y + chipItem.height - nameLine.height - labels.spacing + Style.space(2) : 0
      readonly property bool oneLine: header.aside === "" && sayFull.lineCount === 1
      readonly property bool stacked: fits && (header.aside !== "" || !oneLine)
      readonly property real besideWidth: fullWidth
      readonly property int sayLines: header.aside !== "" ? 1 : 2
      readonly property bool fits: header.sayBeside && header.say !== ""
          && (oneLine || fullWidth > header.look.small * 6 && sayProbe.lineCount > 0 && sayProbe.lineCount <= sayLines)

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

      Row {
        id: trailingRow
        anchors.right: parent.right
        anchors.verticalCenter: valueText.verticalCenter
        spacing: Style.space(6)
      }

      // Measures the sentence at the width beside the figure, less the spare.
      Text {
        id: sayProbe
        visible: false
        width: Math.max(1, valueRow.fullWidth - header.look.small * 2)
        textFormat: Text.PlainText
        text: header.say
        font.family: header.look.fontFamily
        font.pixelSize: header.look.small
        wrapMode: Text.WordWrap
      }

      Text {
        id: sayFull
        visible: false
        width: Math.max(1, valueRow.fullWidth - header.look.small * 2)
        textFormat: Text.PlainText
        text: header.say
        font.family: header.look.fontFamily
        font.pixelSize: header.look.small
        wrapMode: Text.WordWrap
      }

      FontMetrics {
        id: sayMetrics
        font.family: header.look.fontFamily
        font.pixelSize: header.look.small
      }

      Column {
        id: beside
        x: valueRow.besideX
        width: valueRow.besideWidth
        // The last line's baseline on the figure's baseline; never above the row.
        y: Math.max(valueRow.chipClear, valueText.baselineOffset - (height - (valueRow.fits ? sayMetrics.descent : asideMetrics.descent)))
        spacing: 0

        Text {
          id: asideInline
          visible: header.aside !== ""
          width: parent.width
          textFormat: Text.PlainText
          text: header.aside
          color: header.look.dim
          font.family: header.look.fontFamily
          font.pixelSize: header.look.body
          font.features: { "tnum": 1 }
          elide: Text.ElideRight
          FontMetrics { id: asideMetrics; font: asideInline.font }
        }

        Text {
          id: sayInline
          visible: valueRow.fits
          width: parent.width
          textFormat: Text.PlainText
          text: header.say
          color: header.sayColor
          font.family: header.look.fontFamily
          font.pixelSize: header.look.small
          font.features: { "tnum": 1 }
          wrapMode: Text.WordWrap
          maximumLineCount: valueRow.sayLines
          elide: Text.ElideRight
        }
      }
    }

    Text {
      id: sayBelow
      visible: text !== "" && !header.sayIsBeside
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
    y: Math.round((header.topLine - height) / 2)
  }
}
