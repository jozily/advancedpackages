// SPDX-License-Identifier: GPL-3.0-or-later
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Fk
import LunarLtk
import LunarLtk.Components
import LunarLtk.Pages.Popups
import Fk.Components.Common

// BP竞技：主帅按座次分配首发。数组一律独立属性初始化为 []，
// 避免组件创建时读到 undefined.length 导致布局绑定崩溃。
GraphicsBox {
  id: root

  readonly property var roomScene: Ltk.roomScene

  property var state: ({})
  property var pool: []
  property var seats: []
  property int nextIndex: 0
  property bool replied: false

  movable: false
  width: roomScene ? roomScene.width : 1280
  height: roomScene ? roomScene.height : 720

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
  function arr(v) { return Array.isArray(v) ? v : []; }
  function calcRows(n) {
    const c = Math.max(0, Number(n) || 0);
    return c <= 0 ? 1 : Math.max(1, Math.round(Math.sqrt(c * 0.62)));
  }
  function calcCols(n) {
    const c = Math.max(0, Number(n) || 0);
    return c <= 0 ? 1 : Math.max(1, Math.ceil(c / calcRows(c)));
  }

  function act(general) {
    ClientInstance.notifyServer("PushRequest", "updateminiassign," + general);
  }

  function applyState(st) {
    if (!st || typeof st !== "object") return;
    root.state = st;
    root.pool = arr(st.pool);
    root.seats = arr(st.seats);
    root.nextIndex = Number(st.nextIndex ?? 0);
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
        model: root.seats
        delegate: Rectangle {
          required property var modelData
          required property int index
          Layout.fillWidth: true
          height: 60
          radius: 6
          color: index === root.nextIndex ? "#4A4A2A" : "#2A2A2A"
          border.width: index === root.nextIndex ? 2 : 1
          border.color: index === root.nextIndex ? "#D2B66B" : "#555555"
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
        columns: root.calcCols(root.pool.length)
        columnSpacing: 0
        rowSpacing: 0
        property int rows: root.calcRows(root.pool.length)

        Repeater {
          model: root.pool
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
    root.x = 0;
    root.y = 0;
    if (!d) return;
    applyState(d.state);
  }

  function updateData(data) {
    if (!Array.isArray(data) || data.length === 0) return;
    const type = data[0];
    if (type === "state") {
      applyState(data[1]);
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
