import CoreLocation
import Foundation
import WeatherKit

@objc public final class CoveWeatherKitBridge: NSObject {

    /// Maps Apple WeatherKit's WeatherCondition to a clean WMO-compatible integer code
    /// so existing Cove UI helpers and serialization stay 100% unified across providers.
    private static func wmoCode(for condition: WeatherCondition) -> Int {
        switch condition {
        case .clear, .hot, .frigid:
            return 0
        case .mostlyClear:
            return 1
        case .partlyCloudy:
            return 2
        case .mostlyCloudy, .cloudy, .windy, .breezy:
            return 3
        case .foggy, .haze, .smoky, .blowingDust:
            return 45
        case .drizzle:
            return 51
        case .freezingDrizzle:
            return 56
        case .rain, .sunShowers:
            return 61
        case .heavyRain:
            return 65
        case .freezingRain, .sleet, .wintryMix:
            return 66
        case .flurries, .snow, .heavySnow, .blizzard, .blowingSnow, .sunFlurries:
            return 73
        case .isolatedThunderstorms, .scatteredThunderstorms, .thunderstorms, .strongStorms, .tropicalStorm, .hurricane:
            return 95
        case .hail:
            return 96
        @unknown default:
            return 2
        }
    }

    /// Fetches live Current, Hourly (12h), and Daily (5d) weather directly through Apple's
    /// official WeatherKit.framework (WeatherService.shared). Callers should check
    /// `+[DKWeatherMonitor isAppleWeatherKitEntitled]` first so builds without a paid
    /// Apple Developer WeatherKit provisioning profile avoid unnecessary XPC auth errors.
    @objc public static func fetchWeather(
        latitude: Double,
        longitude: Double,
        cityName: String,
        regionName: String?,
        usingCustomCity: Bool,
        completion: @escaping (DKWeatherSnapshot?) -> Void
    ) {
        let location = CLLocation(latitude: latitude, longitude: longitude)
        Task { @MainActor in
            do {
                let (current, hourly, daily) = try await WeatherService.shared.weather(
                    for: location,
                    including: .current, .hourly, .daily
                )
                let snap = DKWeatherSnapshot()
                snap.cityName = cityName.isEmpty ? "Current Location" : cityName
                snap.regionName = (regionName?.isEmpty == false) ? regionName : nil
                snap.latitude = latitude
                snap.longitude = longitude
                snap.usingCustomCity = usingCustomCity
                snap.fetchedAt = Date()
                snap.sourceName = "Apple WeatherKit"

                snap.currentTempC = current.temperature.converted(to: .celsius).value
                snap.apparentTempC = current.apparentTemperature.converted(to: .celsius).value
                snap.humidityPercent = max(0, min(100, Int((current.humidity * 100.0).rounded())))
                snap.windSpeedKmh = max(0.0, current.wind.speed.converted(to: .kilometersPerHour).value)
                snap.isDaylight = current.isDaylight
                snap.weatherCode = Self.wmoCode(for: current.condition)
                snap.conditionName = current.condition.description
                snap.symbolName = current.symbolName.isEmpty
                    ? DKWeatherMonitor.symbolName(forWMOCode: snap.weatherCode, isDaylight: snap.isDaylight)
                    : current.symbolName
                snap.uvIndex = Double(current.uvIndex.value)

                let now = Date()
                let hourFormatter = DateFormatter()
                hourFormatter.locale = Locale.current
                hourFormatter.dateFormat = "HH'h'"

                let upcomingHours = hourly.forecast.filter { $0.date.timeIntervalSince(now) >= -3300.0 }.prefix(12)
                var hourEntries: [DKWeatherHourEntry] = []
                for (idx, h) in upcomingHours.enumerated() {
                    let entry = DKWeatherHourEntry()
                    entry.date = h.date
                    entry.hourLabel = (idx == 0) ? "Now" : hourFormatter.string(from: h.date)
                    entry.temperatureC = (idx == 0) ? snap.currentTempC : h.temperature.converted(to: .celsius).value
                    entry.weatherCode = (idx == 0) ? snap.weatherCode : Self.wmoCode(for: h.condition)
                    entry.isDaylight = (idx == 0) ? snap.isDaylight : h.isDaylight
                    entry.symbolName = h.symbolName.isEmpty
                        ? DKWeatherMonitor.symbolName(forWMOCode: entry.weatherCode, isDaylight: entry.isDaylight)
                        : h.symbolName
                    entry.precipitationProbability = max(0, min(100, Int((h.precipitationChance * 100.0).rounded())))
                    hourEntries.append(entry)
                }
                snap.hourlyEntries = hourEntries
                snap.precipitationProbability = hourEntries.prefix(2).map(\.precipitationProbability).max() ?? 0

                let dayFormatter = DateFormatter()
                dayFormatter.locale = Locale.current
                dayFormatter.dateFormat = "EEE"

                var dayEntries: [DKWeatherDayEntry] = []
                for (idx, d) in daily.forecast.prefix(5).enumerated() {
                    let entry = DKWeatherDayEntry()
                    entry.date = d.date
                    entry.isToday = (idx == 0)
                    entry.dayLabel = (idx == 0) ? "Today" : dayFormatter.string(from: d.date).capitalized
                    entry.weatherCode = Self.wmoCode(for: d.condition)
                    entry.symbolName = d.symbolName.isEmpty
                        ? DKWeatherMonitor.symbolName(forWMOCode: entry.weatherCode, isDaylight: true)
                        : d.symbolName
                    entry.lowTempC = d.lowTemperature.converted(to: .celsius).value
                    entry.highTempC = d.highTemperature.converted(to: .celsius).value
                    entry.precipitationProbability = max(0, min(100, Int((d.precipitationChance * 100.0).rounded())))
                    entry.uvIndexMax = Double(d.uvIndex.value)
                    dayEntries.append(entry)
                }
                snap.dailyEntries = dayEntries

                if let today = dayEntries.first {
                    snap.highTempC = today.highTempC
                    snap.lowTempC = today.lowTempC
                    snap.uvIndex = max(snap.uvIndex, today.uvIndexMax)
                } else {
                    snap.highTempC = snap.currentTempC + 2.0
                    snap.lowTempC = snap.currentTempC - 4.0
                }

                completion(snap)
            } catch {
                completion(nil)
            }
        }
    }
}
