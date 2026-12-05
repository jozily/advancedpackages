// SPDX-License-Identifier: GPL-3.0-or-later
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Fk
import LunarLtk
import LunarLtk.Components
import LunarLtk.Pages.Popups
import Fk.Components.Common

// BP竞技：主帅按座次分配首发。布局照官方范式，显式声明 roomScene。
GraphicsBox {
  id: root

  readonly property var roomScene: Ltk.roomScene

  property var state: ({})
  property bool replied: false

  movable: false
  // 弹窗尺寸（非全屏）
  width: Math.min(roomScene.width * 0.92, 1180)
  height: Math.min(roomScene.height * 0.84, 760)

  title.text: Lua.tr("ol__bp_assign")

  function normalizePayload(d) {
    if (d === undefined || d === null) return null;
    if (typeof d === "string") {
      try { return JSON.parse(d); } catch (e) { return null; }
    }
    if (Array.isArray(d)) {
      if (d.length === 0) return null;
      if (typeof d[0] === "string") {
        try { return JSON.parse(d.join(",")); } catch (e) { return null; }
      }
      return d;
    }
    return d;
  }

  function act(general) {
    ClientInstance.notifyServer("PushRequest", "updateminiassign," + general);
  }

  ColumnLayout {
    anchors.fill: parent
    anchors.leftMargin: 16
    anchors.rightMargin: 16
    anchors.topMargin: 34
    anchors.bottomMargin: 12
    spacing: 6

    Text {
      Layout.fillWidth: true
      Layout.preferredHeight: 28
      text: Lua.tr("ol_bp_assign_tip")
      color: "#D2B66B"
      font.pixelSize: 17
      font.bold: true
      horizontalAlignment: Text.AlignHCenter
    }

    // 本方座次分配栏：依次显示每个座位已分到的武将
    RowLayout {
      Layout.fillWidth: true
      Layout.preferredHeight: 70
      spacing: 8
      Repeater {
        model: root.state.seats ?? []
        delegate: Rectangle {
          required property var modelData
          required property int index
          Layout.fillWidth: true
          height: 60
          radius: 6
          color: index === (root.state.nextIndex ?? 0) ? "#4A4A2A" : "#2A2A2A"
          border.width: index === (root.state.nextIndex ?? 0) ? 2 : 1
          border.color: index === (root.state.nextIndex ?? 0) ? "#D2B66B" : "#555555"
          Column {
            anchors.centerIn: parent
            spacing: 2
            Text {
              text: (modelData.screenName ?? ("座位" + (modelData.seat ?? ""))) + " (座" + (modelData.seat ?? "") + ")"
              color: "#C8C8C8"
              font.pixelSize: 12
            }
            Text {
              text: modelData.general ? Lua.tr(modelData.general) : Lua.tr("ol_bp_assign_wait")
              color: modelData.general ? "#E3C97A" : "#888888"
              font.pixelSize: 14
              font.bold: !!modelData.general
            }
          }
        }
      }
    }

    // 私域池：点击即分配给当前座位；Item 包裹 + scale 自适应
    Item {
      id: gridArea
      Layout.fillWidth: true
      Layout.fillHeight: true

      Rectangle {
        anchors.fill: parent
        radius: 10
        color: "#33000000"
        border.width: 1
        border.color: "#66C9A063"
      }

      Grid {
        id: generalGrid
        anchors.fill: parent
        anchors.margins: 4
        columns: Math.max(1, Math.ceil((root.state.pool ?? []).length / Math.max(1, Math.round(Math.sqrt((root.state.pool ?? []).length * 0.62)))))
        columnSpacing: 0
        rowSpacing: 0
        property int rows: Math.max(1, Math.round(Math.sqrt((root.state.pool ?? []).length * 0.62)))

        Repeater {
          model: root.state.pool ?? []
          delegate: Item {
            required property string modelData
            required property int index
            width: generalGrid.width / generalGrid.columns
            height: generalGrid.height / generalGrid.rows

            GeneralCardItem {
              id: card
              anchors.centerIn: parent
              width: 93
              height: 130
              dataModel: Ltk.createGeneralCardModel(modelData)
              selectable: true
              scale: Math.min(parent.width / 93, parent.height / 130)
              transformOrigin: Item.Center

              onClicked: root.act(modelData)
              onRightClicked: root.roomScene.showInfoPopup(
                Qt.createComponent("LunarLtk.Pages.InfoPopups", "GeneralDetail"), { generals: [modelData] });
            }
          }
        }
      }
    }
  }

  function loadData(data) {
    const d = normalizePayload(data);
    if (!d) return;
    if (d.state) root.state = d.state;
  }

  function updateData(data) {
    if (!Array.isArray(data) || data.length === 0) return;
    const type = data[0];
    if (type === "state") {
      root.state = data[1];
    } else if (type === "finished" || type === "assign-done") {
      if (!root.replied) {
        root.replied = true;
        close();
        Ltk.roomModel.deActivate();
        ClientInstance.replyToServer("", "done");
      }
    }
  }
}
