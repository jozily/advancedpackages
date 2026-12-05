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
    root.myTurn = !!side && side === root.selfSide && root.selfId > 0;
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
    ClientInstance.notifyServer("PushRequest", "updatemini," + doing + "," + general);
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
    computeTurn();
  }

  function updateData(data) {
    if (data === "" || (Array.isArray(data) && data.length === 0)) {
      if (!root.replied) {
        root.replied = true;
        close();
        Ltk.roomModel.deActivate();
        ClientInstance.replyToServer("", "done");
      }
      return;
    }
    if (typeof data !== "string" || data.indexOf("sync,") !== 0) return;
    const payload = normalizePayload(data.slice(5));
    if (!payload || payload.type !== "state") return;
    root.state = payload.state;
    computeTurn();
  }
}
