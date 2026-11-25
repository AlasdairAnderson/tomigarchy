import QtQuick
import qs.Commons as Commons

Rectangle {
  id: pill

  property string text: ""
  property string uiFont: Commons.Style.font.family
  property color textColor: Commons.Color.foreground
  property bool bold: false
  property bool clickable: false
  property string clickAreaObjectName: ""
  property int horizontalPadding: Commons.Style.space(10)
  property int pillHeight: Commons.Style.space(18)
  property int pillRadius: Commons.Style.cornerRadius > 0
    ? Math.min(Commons.Style.cornerRadius, Math.floor(pillHeight / 2))
    : Math.floor(pillHeight / 2)

  signal clicked()

  implicitHeight: pillHeight
  implicitWidth: pillText.implicitWidth + horizontalPadding
  height: pillHeight
  width: implicitWidth
  radius: pillRadius

  Text {
    id: pillText
    anchors.centerIn: parent
    text: pill.text
    color: pill.textColor
    font.family: pill.uiFont
    font.pixelSize: Commons.Style.font.caption
    font.bold: pill.bold
  }

  MouseArea {
    objectName: pill.clickAreaObjectName
    anchors.fill: parent
    visible: pill.clickable
    enabled: pill.clickable && pill.visible
    cursorShape: Qt.PointingHandCursor
    onClicked: pill.clicked()
  }
}
