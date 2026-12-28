import SwiftUI

struct SearchFiltersView: View {
    @Bindable var controller: AppController
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("筛选").font(.headline)
                Spacer()
                Button("清除") { controller.searchScope = SearchScope() }.buttonStyle(.plain)
            }
            Picker("类型", selection: $controller.searchScope.kind) {
                Text("全部类型").tag("")
                ForEach(ClipKind.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
            }
            Picker("来源", selection: $controller.searchScope.application) {
                Text("全部应用").tag("")
                ForEach(controller.sourceApplications, id: \.id) { Text($0.name).tag($0.id) }
            }
            Picker("时间", selection: $controller.searchScope.period) {
                ForEach(SearchScope.Period.allCases, id: \.rawValue) { Text($0.title).tag($0) }
            }
            Picker("设备", selection: $controller.searchScope.device) {
                Text("全部设备").tag("")
                ForEach(controller.sourceDevices, id: \.self) { Text($0).tag($0) }
            }
            HStack {
                Text(L10n.fmt("%lld 项结果", controller.visibleClips.count)).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("完成") { controller.showSearchFilters = false; controller.focusSearch(false) }
            }
        }
        .padding(18).frame(width: 300)
    }
}
