// SPDX-License-Identifier: GPL-3.0-or-later
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Fk
import LunarLtk
import LunarLtk.Components
import LunarLtk.Pages.Popups
import Fk.Components.Common

// BP竞技：公共池禁用与选将（逐玩家轮流 + 两段式确认/取消 + 单步倒计时）
// 关键：所有数组都用独立属性并初始化为 []（照官方 2v2_bp.qml）。
// 早期版本把数组放在 state:({}) 里，组件创建瞬间 state.pool 是 undefined，
// columns: calcCols(state.pool.length) 抛 TypeError 导致绑定崩溃 -> UI 挤成一团、
// 按钮挤成 0 宽点不到。这里绝不让任何绑定在初始化阶段读到 undefined.length。
GraphicsBox {
  id: root

  readonly property var roomScene: Ltk.roomScene

  // 原始 state 仅作留存；布局只读下面的独立属性
  property var state: ({})
  property var pool: []
  property var banSteps: []
  property var pickSteps: []
  property var banned: []
  property var picked: ({ warm: [], cool: [] })
  property var turns: []

  property int selfId: -1
  property bool replied: false
  property string selectedGeneral: ""
  property int turnId: -1
  property string turnSide: ""
  property int turnSeat: 0
  property bool myTurn: false
  property int step: 1
  property int totalSteps: 0
  property int pickNum: 0
  property int timeoutSec: 20
  property int remain: 20
  property string phaseText: ""

  movable: false
  width: roomScene ? roomScene.width : 1280
  height: roomScene ? roomScene.height : 720

  title.text: Lua.tr("ol__bp_pick")

  function calcRows(n) {
    const c = Math.max(0, Number(n) || 0);
    if (c <= 0) return 1;
    return Math.max(1, Math.round(Math.sqrt(c * 0.62)));
  }
  function calcCols(n) {
    const c = Math.max(0, Number(n) || 0);
    if (c <= 0) return 1;
    return Math.max(1, Math.ceil(c / calcRows(c)));
  }
  function arr(v) { return Array.isArray(v) ? v : []; }

  function normalizePayload(d) {
    if (d === undefined || d === null) return null;
    if (typeof d === "string") { try { return JSON.parse(d); } catch (e) { return null; } }
    if (Array.isArray(d)) {
      if (d.length === 0) return null;
      if (typeof d[0] === "string") { try { return JSON.parse(d.join(",")); } catch (e) { return null; } }
      return d;
    }
    return d;
  }

  function sideName(side) {
    return side === "cool" ? Lua.tr("cool_side") : Lua.tr("warm_side");
  }

  function computeTurn(st) {
    root.turnId = Number(st.turnId ?? -1);
    root.turnSide = String(st.turnSide ?? "");
    root.turnSeat = Number(st.turnSeat ?? 0);
    root.timeoutSec = Number(st.timeout ?? 20);
    root.step = Number(st.step ?? 1);
    root.totalSteps = Number(st.totalSteps ?? 0);
    root.myTurn = (root.turnId > 0 && root.turnId === root.selfId && st.phase !== "done");
    const nBan = arr(root.banSteps).length;
    if (st.phase === "done") {
      root.phaseText = Lua.tr("ol_bp_done");
    } else if (root.step <= nBan) {
      root.phaseText = Lua.tr("ol_bp_ban_turn").arg(sideName(root.turnSide));
    } else {
      root.phaseText = Lua.tr("ol_bp_pick_turn").arg(sideName(root.turnSide));
    }
  }

  // 统一把服务端 state 展开到独立属性；任何缺失字段都降级为空
  function applyState(st) {
    if (!st || typeof st !== "object") return;
    root.state = st;
    root.pool = arr(st.pool);
    root.banSteps = arr(st.banSteps);
    root.pickSteps = arr(st.pickSteps);
    root.banned = arr(st.banned);
    root.picked = (st.picked && typeof st.picked === "object") ? st.picked : ({ warm: [], cool: [] });
    root.turns = arr(st.turns);
    root.pickNum = Number(st.pickNum ?? 0);
    computeTurn(st);
  }

  // 选中/取消只在本地，不提交；确认才发请求
  function toggleSelect(g) {
    if (!root.myTurn) return;
    root.selectedGeneral = (root.selectedGeneral === g) ? "" : g;
  }
  function confirmSelect() {
    if (!root.myTurn || root.selectedGeneral === "") return;
    const doing = root.step <= arr(root.banSteps).length ? "ban" : "pick";
    countdown.stop();
    ClientInstance.notifyServer("PushRequest",
      "updatemini," + doing + "," + root.selectedGeneral + "," + root.selfId);
    root.selectedGeneral = "";
  }
  function cancelSelect() { root.selectedGeneral = ""; }

  function restartCountdown() {
    countdown.stop();
    root.remain = root.timeoutSec;
    if (root.myTurn) countdown.start();
  }
  function onTimeout() {
    if (!root.myTurn) return;
    ClientInstance.notifyServer("PushRequest", "updatemini,timeout," + root.selfId);
  }

  Timer {
    id: countdown
    interval: 1000
    repeat: true
    running: false
    onTriggered: {
      root.remain--;
      if (root.remain <= 0) { stop(); root.onTimeout(); }
    }
  }

  ColumnLayout {
    anchors.fill: parent
    anchors.leftMargin: 16
    anchors.rightMargin: 16
    anchors.topMargin: 34
    anchors.bottomMargin: 12
    spacing: 6

    // 阶段提示 + 本步倒计时（仅操作方显示）
    RowLayout {
      Layout.fillWidth: true
      Layout.preferredHeight: 28
      spacing: 12
      Text {
        Layout.fillWidth: true
        text: root.phaseText
        color: root.myTurn ? "#D2B66B" : "#C8C8C8"
        font.pixelSize: 18
        font.bold: root.myTurn
        style: Text.Outline
        styleColor: "black"
        horizontalAlignment: Text.AlignHCenter
      }
      Text {
        text: root.myTurn ? (Lua.tr("ol_bp_countdown") + " " + Math.max(0, root.remain) + "s") : ""
        color: "#FFD700"
        font.pixelSize: 15
        font.bold: true
        visible: root.myTurn
      }
    }

    // 流程条：逐玩家序列，当前步金色高亮；冷/暖分色
    Rectangle {
      Layout.fillWidth: true
      Layout.preferredHeight: 56
      color: "#33000000"
      radius: 6
      border.width: 1
      border.color: "#55C9A063"
      Column {
        anchors.fill: parent
        anchors.margins: 3
        spacing: 1
        Text {
          text: Lua.tr("ol_bp_flow_ban")
          color: "#E08A8A"
          font.pixelSize: 11
        }
        Row {
          spacing: 3
          Repeater {
            model: root.banSteps
            Rectangle {
              required property string modelData
              required property int index
              width: 22; height: 15; radius: 3
              color: root.step === index + 1 ? "#D2B66B"
                : (modelData === "cool" ? "#3A5A7A" : "#7A5A3A")
              Text { anchors.centerIn: parent; text: sideName(modelData).slice(0, 1); color: "white"; font.pixelSize: 10 }
            }
          }
        }
        Text {
          text: Lua.tr("ol_bp_flow_pick")
          color: "#E3C97A"
          font.pixelSize: 11
        }
        Row {
          spacing: 3
          Repeater {
            model: root.pickSteps
            Rectangle {
              required property string modelData
              required property int index
              property int absStep: arr(root.banSteps).length + index + 1
              width: 22; height: 15; radius: 3
              color: root.step === absStep ? "#D2B66B"
                : (modelData === "cool" ? "#3A5A7A" : "#7A5A3A")
              Text { anchors.centerIn: parent; text: sideName(modelData).slice(0, 1); color: "white"; font.pixelSize: 10 }
            }
          }
        }
      }
    }

    RowLayout {
      Layout.fillWidth: true
      spacing: 10
      Text {
        text: Lua.tr("ol_bp_banned") + "(" + arr(root.banned).length + ")"
        font.pixelSize: 13
        color: "#E08A8A"
      }
      Text {
        text: Lua.tr("ol_bp_warm_picked") + "(" + arr(root.picked.warm).length + "/" + root.pickNum + ")"
        font.pixelSize: 13
        color: "#E3C97A"
      }
      Text {
        text: Lua.tr("ol_bp_cool_picked") + "(" + arr(root.picked.cool).length + "/" + root.pickNum + ")"
        font.pixelSize: 13
        color: "#7FB6E3"
      }
      Text {
        Layout.fillWidth: true
        text: root.step + " / " + root.totalSteps
        font.pixelSize: 13
        color: "#A8A8A8"
        horizontalAlignment: Text.AlignRight
      }
    }

    Text {
      Layout.fillWidth: true
      text: (root.state.message && Number(root.state.messageTo ?? 0) === root.selfId)
            ? Lua.tr(root.state.message) : ""
      color: "#E08A8A"
      font.pixelSize: 13
      horizontalAlignment: Text.AlignHCenter
      visible: text !== ""
    }

    // 武将网格：Item 包裹 + scale 自适应（照官方 2v2_bp.qml）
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
              selectable: root.myTurn
              scale: Math.min(parent.width / 93, parent.height / 130)
              transformOrigin: Item.Center

              Rectangle {
                anchors.fill: parent
                color: "transparent"
                border.width: 3
                border.color: "#FFD700"
                visible: root.myTurn && root.selectedGeneral === modelData
                z: 4
              }

              onClicked: root.toggleSelect(modelData)
              onRightClicked: root.roomScene.showInfoPopup(
                Qt.createComponent("LunarLtk.Pages.InfoPopups", "GeneralDetail"), { generals: [modelData] });
            }
          }
        }
      }
    }

    // 确认 / 取消：两段式提交，避免误点即定
    RowLayout {
      Layout.fillWidth: true
      Layout.preferredHeight: 40
      spacing: 16
      Item { Layout.fillWidth: true }
      Button {
        text: Lua.tr("ol_bp_cancel")
        enabled: root.myTurn && root.selectedGeneral !== ""
        onClicked: root.cancelSelect()
      }
      Button {
        text: Lua.tr("ol_bp_confirm")
        enabled: root.myTurn && root.selectedGeneral !== ""
        onClicked: root.confirmSelect()
      }
      Item { Layout.fillWidth: true }
    }
  }

  function loadData(data) {
    const d = normalizePayload(data);
    root.x = 0;
    root.y = 0;
    root.selfId = d && d.selfId !== undefined ? Number(d.selfId) : Number(Cpp.self.id);
    if (!d) return;
    applyState(d.state);
    root.restartCountdown();
  }

  function updateData(data) {
    if (!Array.isArray(data) || data.length === 0) return;
    const type = data[0];
    if (type === "state") {
      const st = data[1];
      if (!st) return;
      applyState(st);
      root.selectedGeneral = "";   // 每步重置选中
      root.restartCountdown();
    } else if (type === "finished") {
      countdown.stop();
      if (!root.replied) {
        root.replied = true;
        close();
        Ltk.roomModel.deActivate();
        ClientInstance.replyToServer("", "done");
      }
    }
  }
}
