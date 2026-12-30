import CaptureCore
import Foundation

/// Locale-aware text for task data. Amounts and volumes are shown exactly as the server sent them.
extension LanguageSettings {
    var code: String { current.rawValue }

    func number(_ value: Decimal, digits: Int = 2) -> String {
        value.formatted(.number.precision(.fractionLength(0...digits)).locale(current.locale))
    }

    /// The platform stores every currency in hundredths. Rupiah has no visible fraction.
    func money(_ minor: Int64, _ currency: String) -> String {
        let digits = currency == "IDR" ? 0 : 2
        return (Decimal(minor) / 100).formatted(.currency(code: currency).precision(.fractionLength(digits)).locale(current.locale))
    }

    func money(_ reward: Reward) -> String { money(reward.grossMinor, reward.currency) }

    /// A basis that this version does not know is left out.
    func volume(_ milli: Int64, _ basis: Reward.Basis?) -> String {
        let volume = number(Decimal(milli) / 1000, digits: 3)
        return basis.map { callAsFunction(.taskRewardBasis, callAsFunction($0.label), volume) } ?? volume
    }

    func volume(_ reward: Reward) -> String { volume(reward.volumeMilli, reward.basis) }

    func duration(of task: TaskSummary) -> String {
        let minimum = number(Decimal(task.minDurationMS) / 60_000), maximum = number(Decimal(task.maxDurationMS) / 60_000)
        return minimum == maximum ? callAsFunction(.taskDurationExact, minimum) : callAsFunction(.taskDurationRange, minimum, maximum)
    }

    func places(_ task: TaskSummary) -> String { task.allowedCountries.map(country).formatted(.list(type: .and).locale(current.locale)) }
    func country(_ code: String) -> String { current.locale.localizedString(forRegionCode: code) ?? code }

    func dateTime(_ date: Date) -> String { date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: current.locale)) }

    func date(_ date: Date) -> String { date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: current.locale)) }
    func time(_ date: Date) -> String { date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: current.locale)) }

    /// Seconds appear only in the last minute.
    func remaining(until end: Date, from now: Date) -> String {
        let seconds = max(0, end.timeIntervalSince(now))
        let units: Set<Duration.UnitsFormatStyle.Unit> = seconds < 60 ? [.seconds] : [.days, .hours, .minutes]
        return Duration.seconds(seconds.rounded(.down)).formatted(
            .units(allowed: units, width: .wide, maximumUnitCount: 2, fractionalPart: .hide(rounded: .down)).locale(current.locale))
    }

    /// Position in a recording: 03:07, or 1:02:09 from one hour.
    func clock(_ milliseconds: Int) -> String {
        let duration = Duration.milliseconds(milliseconds)
        let style: Duration.TimeFormatStyle = milliseconds < 3_600_000 ? .time(pattern: .minuteSecond(padMinuteToLength: 2, fractionalSecondsLength: 0, roundFractionalSeconds: .down))
            : .time(pattern: .hourMinuteSecond(padHourToLength: 1, fractionalSecondsLength: 0, roundFractionalSeconds: .down))
        return duration.formatted(style.locale(current.locale))
    }

    /// A length in words, in whole seconds.
    func length(_ milliseconds: Int) -> String {
        Duration.seconds(milliseconds / 1000).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide).locale(current.locale))
    }

    func percent(_ value: Int) -> String { (Double(value) / 100).formatted(.percent.locale(current.locale)) }

    func bytes(_ count: Int64) -> String { count.formatted(.byteCount(style: .file).locale(current.locale)) }
}

extension Mounting {
    var label: CaptureStringKey {
        switch self {
        case .head: .taskEquipmentHeadstrap
        case .chest: .taskMountChest
        case .glasses: .taskMountGlasses
        case .handheld: .taskMountHandheld
        case .other: .taskMountOther
        }
    }
}

private extension Reward.Basis {
    var label: CaptureStringKey {
        switch self {
        case .fixed: .rewardBasisFixed
        case .hourly: .rewardBasisHourly
        case .acceptedVideoHour: .rewardBasisAcceptedVideoHour
        case .session: .rewardBasisSession
        case .task: .rewardBasisTask
        case .frame: .rewardBasisFrame
        case .clip: .rewardBasisClip
        case .annotationUnit: .rewardBasisAnnotationUnit
        case .qaUnit: .rewardBasisQaUnit
        case .project: .rewardBasisProject
        case .milestone: .rewardBasisMilestone
        }
    }
}
