import QtQuick
import QtQuick.Layouts
import Fk
import LunarLtk
import LunarLtk.Components
import LunarLtk.Pages.Popups
import Fk.Components.Common

GraphicsBox {
  id: root

  property var state: ({})
  property int selfId: 0
  property bool replied: false
  property string selfSide: ""
  property string phaseText: ""
  property bool myTurn: false
  property int turnId: -1
  property int selfId: 0
  property var controlledIds: []

  width: Math.min(roomScene.width * 0.92, 1180)
  height: Math.min(roomScene.height * 0.84, 760)

  title.text: Lua.tr("ol__bp_pick")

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

  function sideName(side) {
    return side === "cool" ? Lua.tr("cool_side") : Lua.tr("warm_side");
  }

  function sideOfSelf() {
    const players = root.state.players ?? [];
    for (let i = 0; i < players.length; i++) {
      if (Number(players[i].id) === root.selfId) {
        return players[i].role && players[i].role.startsWith("cool") ? "cool" : "warm";
      }
    }
    return "";
  }

  function computeTurn() {
    const st = root.state;
    const totalBan = (st.banSteps ?? []).length;
    let side = "";
    let phase = "";
    if ((st.step ?? 1) <= totalBan) {
      side = st.banSteps[st.step - 1];
      phase = "ban";
    } else if ((st.step ?? 1) <= totalBan + (st.pickSteps ?? []).length) {
      side = st.pickSteps[st.step - 1 - totalBan];
      phase = "pick";
    }
    root.selfSide = sideOfSelf();
    // 优先用服务端下发的 turnId 判断轮到谁，避免本地 role/id 比对出错
    root.myTurn = (st.turnId ?? -1) > 0 && Number(st.turnId) === Number(root.selfId) && root.selfId > 0;
    if ((st.phase ?? "") === "done") {
      root.phaseText = Lua.tr("ol_bp_done");
      root.myTurn = false;
    } else if (phase === "ban") {
      root.phaseText = Lua.tr("ol_bp_ban_turn").arg(sideName(side));
    } else if (phase === "pick") {
      root.phaseText = Lua.tr("ol_bp_pick_turn").arg(sideName(side));
    } else {
      root.phaseText = "";
    }
  }

  function act(doing, general) {
    if (!root.myTurn) return;
    const want = doing === "ban" ? "ban" : "pick";
    const totalBan = (root.state.banSteps ?? []).length;
    const phase = (root.state.step ?? 1) <= totalBan ? "ban" : "pick";
    if (want !== phase) return;
    ClientInstance.notifyServer("PushRequest", "updatemini," + doing + "," + general + "," + root.turnId);
  }

  ColumnLayout {
    anchors.fill: parent
    anchors.margins: 8
    spacing: 6

    Text {
      Layout.fillWidth: true
      text: root.phaseText
      color: root.myTurn ? "#D2B66B" : "#C8C8C8"
      font.pixelSize: 18
      font.bold: root.myTurn
      horizontalAlignment: Text.AlignHCenter
    }

    // 流程条：Ban 逐次序列 + Pick 蛇形逐次序列，当前步高亮
    Rectangle {
      Layout.fillWidth: true
      Layout.preferredHeight: 56
      color: "#33000000"
      radius: 6
      border.width: 1
      border.color: "#55C9A063"
      Column {
        anchors.fill: parent
        anchors.margins: 5
        spacing: 3
        Row {
          spacing: 3
          Text {
            text: Lua.tr("ol_bp_flow_ban")
            color: "#E08A8A"
            font.pixelSize: 12
            width: 66
            anchors.verticalCenter: parent.verticalCenter
          }
          Repeater {
            model: root.state.banSteps ?? []
            Rectangle {
              required property string modelData
              required property int index
              width: 24; height: 18; radius: 3
              color: (root.state.step ?? 1) === index + 1 ? "#D2B66B" : (modelData === "cool" ? "#3A5A7A" : "#7A5A3A")
              Text {
                anchors.centerIn: parent
                text: modelData === "cool" ? Lua.tr("cool_short") : Lua.tr("warm_short")
                color: "white"; font.pixelSize: 11; font.bold: true
              }
            }
          }
        }
        Row {
          spacing: 3
          Text {
            text: Lua.tr("ol_bp_flow_pick")
            color: "#E3C97A"
            font.pixelSize: 12
            width: 66
            anchors.verticalCenter: parent.verticalCenter
          }
          Repeater {
            model: root.state.pickSteps ?? []
            Rectangle {
              required property string modelData
              required property int index
              property int absStep: (root.state.banSteps ?? []).length + index + 1
              width: 24; height: 18; radius: 3
              color: (root.state.step ?? 1) === absStep ? "#D2B66B" : (modelData === "cool" ? "#3A5A7A" : "#7A5A3A")
              Text {
                anchors.centerIn: parent
                text: modelData === "cool" ? Lua.tr("cool_short") : Lua.tr("warm_short")
                color: "white"; font.pixelSize: 11; font.bold: true
              }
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
        font.pixelSize: 14
        color: "#E08A8A"
      }
      Text {
        text: Lua.tr("ol_bp_warm_picked") + "(" + ((root.state.picked ?? {}).warm ?? []).length + "/" + (root.state.pickNum ?? 0) + ")"
        font.pixelSize: 14
        color: "#E3C97A"
      }
      Text {
        text: Lua.tr("ol_bp_cool_picked") + "(" + ((root.state.picked ?? {}).cool ?? []).length + "/" + (root.state.pickNum ?? 0) + ")"
        font.pixelSize: 14
        color: "#7FB6E3"
      }
    }

    Text {
      Layout.fillWidth: true
      text: root.state.message && Number(root.state.messageTo ?? 0) === root.selfId ? root.state.message : ""
      color: "#E08A8A"
      font.pixelSize: 13
      horizontalAlignment: Text.AlignHCenter
      visible: text !== ""
    }

    Grid {
      Layout.fillWidth: true
      Layout.fillHeight: true
      columns: Math.max(6, Math.floor(width / 96))
      spacing: 4
      Repeater {
        model: root.state.pool ?? []
        GeneralCardItem {
          required property string modelData
          width: 88
          height: 120
          dataModel: Ltk.createGeneralCardModel(modelData)
          selectable: root.myTurn
          onClicked: {
            const totalBan = (root.state.banSteps ?? []).length;
            const doing = (root.state.step ?? 1) <= totalBan ? "ban" : "pick";
            root.act(doing, modelData);
          }
          onRightClicked: root.parent.showInfoPopup(Qt.createComponent("LunarLtk.Pages.InfoPopups", "GeneralDetail"), { generals: [modelData] });
        }
      }
    }
  }

  function loadData(data) {
    root.selfId = Number(Self.id);
    const d = normalizePayload(data);
    if (!d) return;
    if (d.state) root.state = d.state;
    if (d.turnId !== undefined) root.turnId = d.turnId;
    computeTurn();
  }

  function updateData(data) {
    // 官方协议：data 为数组，data[0] 为类型
    if (!Array.isArray(data) || data.length === 0) return;
    const type = data[0];
    if (type === "state") {
      const st = data[1];
      if (!st) return;
      root.state = st;
      if (st.turnId !== undefined) root.turnId = st.turnId;
      computeTurn();
    } else if (type === "finished") {
      if (!root.replied) {
        root.replied = true;
        close();
        Ltk.roomModel.deActivate();
        ClientInstance.replyToServer("", "done");
      }
    }
  }
}
