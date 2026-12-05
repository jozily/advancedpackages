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
  property bool replied: false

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
    anchors.margins: 8
    spacing: 6

    Text {
      Layout.fillWidth: true
      text: Lua.tr("ol_bp_assign_tip")
      color: "#D2B66B"
      font.pixelSize: 17
      font.bold: true
      horizontalAlignment: Text.AlignHCenter
    }

    // 本方座次分配栏：依次显示每个座位已分到的武将
    RowLayout {
      Layout.fillWidth: true
      spacing: 8
      Repeater {
        model: root.state.seats ?? []
        Rectangle {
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

    // 私域池：点击即分配给当前座位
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
          selectable: true
          onClicked: root.act(modelData)
          onRightClicked: root.parent.showInfoPopup(Qt.createComponent("LunarLtk.Pages.InfoPopups", "GeneralDetail"), { generals: [modelData] });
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
    if (data === "" || (Array.isArray(data) && data.length === 0)) {
      if (!root.replied) {
        root.replied = true;
        close();
        Ltk.roomModel.deActivate();
        ClientInstance.replyToServer("", "done");
      }
      return;
    }
    if (typeof data === "string" && data === "assign-done") {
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
    if (!payload || payload.type !== "assign") return;
    root.state = payload.state;
  }
}
