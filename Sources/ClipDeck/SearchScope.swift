import Foundation

struct SearchScope: Equatable {
    enum Period: String, CaseIterable {
        case all, today, week, month
        var title: String {
            switch self { case .all: L10n.tr("不限时间"); case .today: L10n.tr("今天"); case .week: L10n.tr("最近 7 天"); case .month: L10n.tr("最近 30 天") }
        }
    }
    var kind = ""
    var application = ""
    var device = ""
    var period: Period = .all
    var isEmpty: Bool { kind.isEmpty && application.isEmpty && device.isEmpty && period == .all }

    func includes(_ clip: Clip, now: Date = .now, calendar: Calendar = .current) -> Bool {
        if !kind.isEmpty, clip.kind.rawValue != kind { return false }
        if !application.isEmpty, clip.sourceBundleID != application { return false }
        let name = clip.deviceName.isEmpty ? L10n.tr("这台 Mac") : clip.deviceName
        if !device.isEmpty, name != device { return false }
        switch period {
        case .all: return true
        case .today: return calendar.isDate(clip.lastCopiedAt, inSameDayAs: now)
        case .week: return clip.lastCopiedAt >= now.addingTimeInterval(-7 * 86_400)
        case .month: return clip.lastCopiedAt >= now.addingTimeInterval(-30 * 86_400)
        }
    }
}
