pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design
Item {
    id: host
    required property WorkspaceController workspace
    required property QtObject controller
    Loader {
        anchors.fill: parent
        sourceComponent: host.workspace.tableDocument ? editable : legacy
    }
    Component { id: legacy; Design.ReadonlyTableView { workspace: host.workspace; controller: host.controller } }
    Component {
        id: editable
        ColumnLayout {
            id: root
            readonly property WorkspaceTableDocument tableData: host.workspace.tableDocument
            property int selectedRow: -1
            property int selectedColumn: -1
            property int sortColumn: -1
            property int sortDirection: 1
            property int sortMode: 1
            property bool viewSorted: false
            spacing: 6
            onTableDataChanged: { if(cellEdit)cellEdit.close(); selectedRow=-1;selectedColumn=-1;viewSorted=false }
            function select(row,column){selectedRow=row;selectedColumn=column;selection.text=tableData.cellValue(row,column)}
            function openEditor(){if(selectedRow<0 || !tableData.editable)return;cellEdit.targetTable=tableData;cellEdit.row=selectedRow;cellEdit.column=selectedColumn;cellEdit.version=tableData.revision;value.text=tableData.cellValue(selectedRow,selectedColumn);cellEdit.open()}
            function sort(column){sortDirection=sortColumn===column && sortDirection===1?2:1;sortColumn=column;tableData.sortColumn(column,sortDirection,sortMode);viewSorted=true}
            Connections { target: root.tableData.document; function onContentChanged(){root.viewSorted=false;root.sortColumn=-1;root.selectedRow=-1;root.selectedColumn=-1;selection.text=""} }
            Connections { target: root.tableData; function onFound(row,column){if(row>=0){root.select(row,column);grid.positionViewAtCell(Qt.point(column,row),TableView.Contain)}} }
            RowLayout {
                Layout.fillWidth: true; Layout.margins: 10; spacing: 6
                Text { text: "CSV / TSV"; color: Design.Theme.text; font.bold: true }
                Text { text: root.tableData.rowCount+Design.UiText.get(" 行"); color: Design.Theme.secondary; Layout.fillWidth: true }
                Design.DialogAction { text: Design.UiText.get("新增行"); enabled: root.tableData.editable; onClicked: root.tableData.appendRow() }
                Design.DialogAction { text: Design.UiText.get("编辑单元格"); enabled: root.selectedRow>=0 && root.tableData.editable; onClicked: root.openEditor() }
            }
            Design.StructuredDocumentToolbar { Layout.fillWidth: true; document: root.tableData.document; busy: root.tableData.sorting }
            RowLayout {
                Layout.fillWidth: true; Layout.leftMargin: 10; Layout.rightMargin: 10
                Design.DialogInput { id: query; Layout.fillWidth: true; placeholderText: Design.UiText.get("查找单元格内容"); onAccepted: root.tableData.find(text) }
                Design.DialogAction { text: Design.UiText.get("查找"); onClicked: root.tableData.find(query.text) }
                Design.DialogAction { text: Design.UiText.get(root.sortMode===1?"文本排序":"数字排序"); onClicked: root.sortMode=root.sortMode===1?2:1 }
                Design.DialogAction { text: Design.UiText.get("应用排序"); enabled: root.viewSorted && root.tableData.editable; onClicked: {if(root.tableData.applySort())root.viewSorted=false} }
            }
            Text { Layout.fillWidth: true; Layout.leftMargin: 10; Layout.rightMargin: 10; text: Design.UiText.get(root.tableData.sorting?"正在后台排序…":root.viewSorted?"排序仅影响视图；点击应用排序后保存到文件。":"点击列标题排序；双击单元格编辑。公式作为文本保存。"); color: Design.Theme.secondary; font.pixelSize: Design.Theme.compactSize; wrapMode: Text.Wrap }
            Text { visible: !!root.tableData.error && !root.tableData.document.error; text: Design.UiText.get(root.tableData.error); Layout.fillWidth: true; Layout.margins: 10; color: Design.Theme.warning; textFormat: Text.PlainText; wrapMode: Text.Wrap }
            HorizontalHeaderView {
                Layout.fillWidth: true; syncView: grid; clip: true
                delegate: Rectangle {
                    id: heading
                    required property int column
                    implicitWidth: 180; implicitHeight: 32; color: Design.Theme.surface
                    Text { x: (parent.width-width)/2; y: (parent.height-height)/2; text: (heading.column+1)+(root.sortColumn===heading.column?(root.sortDirection===1?" ↑":" ↓"):""); color: Design.Theme.secondary; font.pixelSize: Design.Theme.captionSize }
                    TapHandler { enabled: !root.tableData.sorting; onTapped: root.sort(heading.column) }
                    HoverHandler { cursorShape: Qt.PointingHandCursor }
                }
            }
            TableView {
                id: grid; objectName: "editableTableGrid"
                Layout.fillWidth: true; Layout.fillHeight: true; clip: true
                model: root.tableData.table; reuseItems: true; rowSpacing: 1; columnSpacing: 1
                columnWidthProvider: column=>180
                delegate: Rectangle {
                    id: cell
                    required property int row
                    required property int column
                    required property string display
                    implicitWidth: 180; implicitHeight: 36
                    color: root.selectedRow===row && root.selectedColumn===column?Design.Theme.hover:row%2?Design.Theme.surface:Design.Theme.background
                    border.width: root.selectedRow===row && root.selectedColumn===column?1:0; border.color: Design.Theme.accent
                    Text { anchors.fill: parent; anchors.margins: 8; text: cell.display.replace(/\r?\n/g," ↵ "); textFormat: Text.PlainText; color: Design.Theme.text; elide: Text.ElideRight; font.pixelSize: Design.Theme.captionSize }
                    TapHandler { onTapped: root.select(cell.row,cell.column); onDoubleTapped: {root.select(cell.row,cell.column);root.openEditor()} }
                }
                ScrollBar.vertical: ScrollBar { width: 6 }
                ScrollBar.horizontal: ScrollBar { height: 6 }
            }
            RowLayout {
                visible: root.selectedRow>=0; Layout.fillWidth: true; Layout.margins: 10
                TextArea { id: selection; Layout.fillWidth: true; Layout.maximumHeight: 100; readOnly: true; selectByMouse: true; wrapMode: TextEdit.Wrap; textFormat: TextEdit.PlainText; color: Design.Theme.text; background: Rectangle { radius: Design.Theme.messageRadius; color: Design.Theme.surface } }
                Design.IconButton { iconName: "copy"; tooltip: Design.UiText.get("复制单元格"); onClicked: host.controller.copyText(root.tableData.cellValue(root.selectedRow,root.selectedColumn)) }
            }
            Item {
                visible: false
            Design.WorkbenchDialog {
                id: cellEdit
                property WorkspaceTableDocument targetTable
                property int row: -1;property int column: -1;property int version: 0
                parent: Overlay.overlay; x: (parent.width-width)/2; y: (parent.height-height)/2
                modal: true; title: Design.UiText.get("编辑单元格"); sizeClass: Design.WorkbenchDialog.Wide; standardButtons: Dialog.NoButton
                contentItem: ColumnLayout {
                    spacing: 12
                    Text { text: (cellEdit.row+1)+" · "+(cellEdit.column+1); color: Design.Theme.secondary }
                    Design.DialogTextArea { id: value; objectName: "tableCellInput"; Layout.fillWidth: true; Layout.preferredHeight: 200 }
                    Text { visible: !!root.tableData.error; text: Design.UiText.get(root.tableData.error); Layout.fillWidth: true; wrapMode: Text.Wrap; color: Design.Theme.warning }
                    Design.WorkbenchDialogActions { Layout.fillWidth: true; primaryText: "应用修改"; onCancelled: cellEdit.close(); onPrimaryRequested: if(cellEdit.targetTable && cellEdit.targetTable===root.tableData && cellEdit.targetTable.editCell(cellEdit.row,cellEdit.column,value.text,cellEdit.version)){cellEdit.close();root.viewSorted=false;root.select(cellEdit.row,cellEdit.column)} }
                }
            }
            }
        }
    }
}
