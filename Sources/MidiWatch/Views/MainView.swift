import SwiftUI

/// The window: the port list, which can be hidden, and the canvas.
struct MainView: View {

    @Environment(MonitorModel.self) private var model

    var body: some View {
        NavigationSplitView(columnVisibility: columns) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 340)
        } detail: {
            CanvasView()
                .navigationTitle("MidiWatch")
                .toolbar { MonitorToolbar(model: model) }
                // The controls need its place in a small window.
                .toolbar(removing: .title)
        }
        .frame(minWidth: 900, minHeight: 600)
        .background(RefreshLink(isRunning: model.isRunning, refresh: model.refresh))
    }

    private var columns: Binding<NavigationSplitViewVisibility> {
        Binding {
            model.settings.sidebarVisible ? .all : .detailOnly
        } set: {
            model.settings.sidebarVisible = $0 != .detailOnly
        }
    }
}
