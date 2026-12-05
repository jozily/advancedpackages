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
// 布局完全照官方 2v2_bp.qml 范式：root.roomScene 必须显式声明，卡片用 Item 包裹并
// scale 自适应，否则 width/height 绑定报 ReferenceError 会让整个界面坍塌、字叠一起、
// 卡片无法点击。
GraphicsBox {
  id: root

  readonly property var roomScene: Ltk.roomScene

  property var state: ({})
  property int selfId: -1
  property var controlledIds: []
  property bool replied: false
  property string selectedGeneral: ""
  property int turnId: -1
  property string turnSide: ""
  property int turnSeat: 0
  property string turnPhase: "ban"
  property bool myTurn: false
  // 服务端下发的"当前步是否由我操控"标量。Lua 数组的 .some/.includes 在 QML 不可靠，
  // 一律以该标量为准；controlledIds 仅用于其它次要展示。
  property bool serverMyTurn: false
  property string bannedSet: ""
  property string pickedSet: ""
  property int timeoutSec: 20
  property int remain: 20
  property string phaseText: ""

  movable: false
  // 弹窗尺寸（非全屏），照最初可显示版本；roomScene 已显式声明，绑定不会坍塌
  width: Math.min(roomScene.width * 0.92, 1200)
  height: Math.min(roomScene.height * 0.88, 800)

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
  function sideShort(side) {
    return side === "cool" ? Lua.tr("cool_short") : Lua.tr("warm_short");
  }

  // 当前 turnId 是否由我操控（官方 2v2_bp.qml controlsPlayer 范式）：
  // 一控多时 turnId 可能是被操控的电脑席位 id（负数），不能用 turnId === selfId 或 turnId > 0。
  function controlsPlayer(pid) {
    // 不用 .some/.includes：Lua table 转成的数组在 QML 里这些方法不可靠。
    // 用下标循环取元素再 Number 比较，稳。
    const ids = root.controlledIds;
    if (!ids) return false;
    for (let i = 0; i < 64; i++) {
      const v = ids[i];
      if (v === undefined || v === null) break;
      if (Number(v) === Number(pid)) return true;
    }
    return false;
  }

  function computeTurn(st) {
    root.turnId = st.turnId ?? -1;
    root.turnSide = st.turnSide ?? "";
    root.turnSeat = st.turnSeat ?? 0;
    // 服务端直接下发当前步的 ban/pick；不要对 Lua 数组取 .length（QML 里不可靠）
    root.turnPhase = st.turnPhase ?? "ban";
    root.timeoutSec = st.timeout ?? 20;
    // 以服务端标量为准，彻底绕开 QML 里不可靠的数组方法
    root.myTurn = root.serverMyTurn && (st.phase ?? "") !== "done";
    const isBan = root.turnPhase === "ban";
    if ((st.phase ?? "") === "done") {
      root.phaseText = Lua.tr("ol_bp_done");
    } else if (isBan) {
      root.phaseText = Lua.tr("ol_bp_ban_turn").arg(sideName(st.turnSide));
    } else {
      root.phaseText = Lua.tr("ol_bp_pick_turn").arg(sideName(st.turnSide));
    }
  }

  // 禁用/已选判定：服务端下发逗号分隔字符串，用 indexOf 稳定判断
  function isBanned(g) {
    return !!(root.bannedSet && root.bannedSet.indexOf("," + g + ",") >= 0);
  }
  function isPicked(g) {
    return !!(root.pickedSet && root.pickedSet.indexOf("," + g + ",") >= 0);
  }
  function isUnavailable(g) { return isBanned(g) || isPicked(g); }

  // 选中/取消只在本地，不提交；确认才发请求
  function toggleSelect(g) {
    if (!root.myTurn || root.isUnavailable(g)) return;
    root.selectedGeneral = (root.selectedGeneral === g) ? "" : g;
  }
  function confirmSelect() {
    if (!root.myTurn || root.selectedGeneral === "") return;
    // 用服务端下发的 turnPhase 判断本步类型，彻底避免对 Lua 数组取 .length
    const doing = root.turnPhase === "ban" ? "ban" : "pick";
    countdown.stop();
    // 第 4 段传 turnId（当前操作席位），一控多时它可能是被操控的电脑席位；
    // 服务端用 controlledIds/serverplayer 判断归属，不能用 selfId。
    ClientInstance.notifyServer("PushRequest",
      "updatemini," + doing + "," + root.selectedGeneral + "," + root.turnId);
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
    // 带上 turnId，服务端据此确认是_current turn 的操控者在超时
    ClientInstance.notifyServer("PushRequest", "updatemini,timeout," + root.turnId);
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
            model: root.state.banSteps ?? []
            Rectangle {
              required property string modelData
              required property int index
              width: 22; height: 15; radius: 3
              color: (root.state.step ?? 1) === index + 1 ? "#D2B66B"
                : (modelData === "cool" ? "#3A5A7A" : "#7A5A3A")
              Text { anchors.centerIn: parent; text: sideShort(modelData); color: "white"; font.pixelSize: 10 }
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
            model: root.state.pickSteps ?? []
            Rectangle {
              required property string modelData
              required property int index
              property int absStep: (root.state.totalBan ?? 0) + index + 1
              width: 22; height: 15; radius: 3
              color: (root.state.step ?? 1) === absStep ? "#D2B66B"
                : (modelData === "cool" ? "#3A5A7A" : "#7A5A3A")
              Text { anchors.centerIn: parent; text: sideShort(modelData); color: "white"; font.pixelSize: 10 }
            }
          }
        }
      }
    }

    RowLayout {
      Layout.fillWidth: true
      spacing: 10
      Text {
        text: Lua.tr("ol_bp_banned") + "(" + (root.state.banned ?? []).length + ")"
        font.pixelSize: 13
        color: "#E08A8A"
      }
      Text {
        text: Lua.tr("ol_bp_warm_picked") + "(" + ((root.state.picked ?? {}).warm ?? []).length + "/" + (root.state.pickNum ?? 0) + ")"
        font.pixelSize: 13
        color: "#E3C97A"
      }
      Text {
        text: Lua.tr("ol_bp_cool_picked") + "(" + ((root.state.picked ?? {}).cool ?? []).length + "/" + (root.state.pickNum ?? 0) + ")"
        font.pixelSize: 13
        color: "#7FB6E3"
      }
      Text {
        Layout.fillWidth: true
        text: (root.state.step ?? 1) + " / " + (root.state.totalSteps ?? 0)
        font.pixelSize: 13
        color: "#A8A8A8"
        horizontalAlignment: Text.AlignRight
      }
    }

    Text {
      Layout.fillWidth: true
      text: root.state.message && controlsPlayer(root.state.messageTo ?? 0)
            ? Lua.tr(root.state.message) : ""
      color: "#E08A8A"
      font.pixelSize: 13
      horizontalAlignment: Text.AlignHCenter
      visible: text !== ""
    }

    // 武将网格：Item 包裹 + scale 自适应（照官方 2v2_bp.qml，避免尺寸坍塌）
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
        columns: root.calcCols((root.state.displayPool ?? root.state.pool ?? []).length)
        columnSpacing: 0
        rowSpacing: 0

        Repeater {
          // 用完整池显示：被禁/已选的将仍在，叠加字样后不可点
          model: root.state.displayPool ?? root.state.pool ?? []
          delegate: Item {
            required property string modelData
            required property int index
            width: generalGrid.width / generalGrid.columns
            height: generalGrid.height / root.calcRows((root.state.displayPool ?? root.state.pool ?? []).length)

            GeneralCardItem {
              id: card
              anchors.centerIn: parent
              width: 93
              height: 130
              dataModel: Ltk.createGeneralCardModel(modelData)
              selectable: root.myTurn && !root.isUnavailable(modelData)
              scale: Math.min(parent.width / 93, parent.height / 130)
              transformOrigin: Item.Center

              // 禁用/已选遮罩 + 字样
              Rectangle {
                anchors.fill: parent
                color: "#CC1A1A1A"
                visible: root.isUnavailable(modelData)
                z: 5
                Text {
                  anchors.centerIn: parent
                  text: root.isBanned(modelData) ? Lua.tr("ol_bp_banned") : Lua.tr("ol_bp_picked")
                  color: root.isBanned(modelData) ? "#FF9A9A" : "#E3C97A"
                  font.pixelSize: 16
                  font.bold: true
                  style: Text.Outline
                  styleColor: "black"
                }
              }

              // 选中高亮框（本地选中，未提交）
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
    // selfId 优先用服务端下发值（弹窗上下文 Self.id 不可靠）
    root.selfId = d && d.selfId !== undefined ? Number(d.selfId) : Number(Cpp.self.id);
    root.controlledIds = d && d.controlledIds ? d.controlledIds : [root.selfId];
    // isMyTurn 标量：初始数据在 d 顶层
    root.serverMyTurn = !!(d && d.isMyTurn !== undefined ? d.isMyTurn
      : (d && d.state && d.state.isMyTurn !== undefined ? d.state.isMyTurn : false));
    if (!d) return;
    if (d.state) {
      root.state = d.state;
      root.bannedSet = d.state.bannedSet ?? "";
      root.pickedSet = d.state.pickedSet ?? "";
      computeTurn(root.state);
    }
    root.restartCountdown();
  }

  function updateData(data) {
    if (!Array.isArray(data) || data.length === 0) return;
    const type = data[0];
    if (type === "state") {
      const st = data[1];
      if (!st) return;
      root.state = st;
      if (st.controlledIds) root.controlledIds = st.controlledIds;
      // isMyTurn 标量：每步广播在 st 里
      if (st.isMyTurn !== undefined) root.serverMyTurn = !!st.isMyTurn;
      root.bannedSet = st.bannedSet ?? "";
      root.pickedSet = st.pickedSet ?? "";
      root.selectedGeneral = "";   // 每步重置选中
      computeTurn(st);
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
