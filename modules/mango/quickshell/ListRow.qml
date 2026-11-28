pragma ComponentBehavior: Bound

// One entry in a detail-page list: name, dim detail, optional side action
// or a switch at the side (switchShown, switchOn).
import QtQuick
import QtQuick.Layouts

Rectangle {
  id: row
  property string label
  property string detail
  property bool active
  property string action: ""
  property bool switchShown: false
  property bool switchOn: false
  // One step lighter on a card that is itself Config.raised.
  property color activeColor: Config.raised
  signal clicked()
  signal actionClicked()

  implicitWidth: 308
  implicitHeight: 48
  radius: Config.pillRadius
  color: active ? activeColor : "transparent"

  HoverArea {
    anchors.fill: parent
    onClicked: row.clicked()
  }

  ColumnLayout {
    anchors.left: parent.left
    anchors.right: row.switchShown ? track.left : actionText.left
    anchors.leftMargin: 12
    anchors.rightMargin: 8
    anchors.verticalCenter: parent.verticalCenter
    spacing: 0
    RailText {
      Layout.fillWidth: true
      text: row.label
      font.weight: row.active ? Font.Bold : Font.Normal
      elide: Text.ElideRight
    }
    Detail {
      visible: text !== ""
      text: row.detail
    }
  }

  Detail {
    id: actionText
    anchors.right: parent.right
    anchors.rightMargin: 12
    anchors.verticalCenter: parent.verticalCenter
    text: row.action
    HoverArea {
      anchors.fill: parent
      anchors.margins: -6
      onClicked: row.actionClicked()
    }
  }

  Rectangle {
    id: track
    visible: row.switchShown
    anchors.right: parent.right
    anchors.rightMargin: 12
    anchors.verticalCenter: parent.verticalCenter
    implicitWidth: 34
    implicitHeight: 20
    radius: height / 2
    color: row.switchOn ? Config.fg : Config.raised3
    Behavior on color { ColorAnimation { duration: Config.fast } }

    Rectangle {
      width: 14
      height: 14
      radius: height / 2
      y: 3
      x: row.switchOn ? parent.width - width - 3 : 3
      color: row.switchOn ? Config.onAccent : Config.dim
      Behavior on x { Anim {} }
    }
  }
}
