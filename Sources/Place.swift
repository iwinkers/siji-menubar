import Foundation
import CoreLocation
import Combine

/// 当前位置：日出日落、月出月落都按这里的经纬度算，标题显示地名（如「绍兴 · 越城」）。
/// 拿不到定位时退回上次记住的位置，再退回绍兴越城，并在标题里标明「未定位」。
final class Place: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = Place()

    struct Spot {
        var lat: Double
        var lon: Double
        var name: String
        /// 是否真的来自定位（false = 默认值或缓存兜底）
        var fromDevice: Bool
    }

    private static let fallback = Spot(lat: SkyToday.latitude,
                                       lon: SkyToday.longitude,
                                       name: "绍兴 · 越城",
                                       fromDevice: false)

    @Published private(set) var spot: Spot = Place.fallback
    /// 定位/授权状态，面板里可以据此提示
    @Published private(set) var status: CLAuthorizationStatus = .notDetermined

    private let manager = CLLocationManager()
    private let geocoder = CLGeocoder()
    private var asking = false
    private var started = false

    private override init() {
        super.init()
        if let saved = UserDefaults.standard.dictionary(forKey: "place.spot"),
           let lat = Place.number(saved["lat"]),
           let lon = Place.number(saved["lon"]),
           let name = saved["name"] as? String {
            spot = Spot(lat: lat, lon: lon, name: name, fromDevice: true)
        }
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        status = manager.authorizationStatus
    }

    /// 启动时只登记状态，不弹权限：没有坐标时也等你切到潮汐页再说
    func start() {
        started = true
        status = manager.authorizationStatus
        requestOnce()
    }

    /// 每次打开潮汐页调：只有「一次坐标都没拿到、也没缓存」时才请求授权，
    /// 之后一律用已授权（或已缓存）的坐标，不再反复弹窗
    func refresh() {
        started = true
        status = manager.authorizationStatus
        // 还没拿到设备定位（兜底/默认值 fromDevice=false）且系统尚未授权时，才申请一次定位权限
        if !spot.fromDevice && status == .notDetermined {
            manager.requestWhenInUseAuthorization()
            return
        }
        requestOnce()
    }

    func requestOnce() {
        let s = manager.authorizationStatus
        status = s
        guard s == .authorized || s == .authorizedAlways else { return }
        guard !asking else { return }
        asking = true
        manager.requestLocation()
    }

    // MARK: - CLLocationManagerDelegate

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        status = manager.authorizationStatus
        requestOnce()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        asking = false
        guard let loc = locations.last else { return }
        spot = Spot(lat: loc.coordinate.latitude,
                    lon: loc.coordinate.longitude,
                    name: spot.name,
                    fromDevice: true)
        save()
        reverseGeocode(loc)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        asking = false
    }

    // MARK: - 地名

    private func reverseGeocode(_ location: CLLocation) {
        geocoder.cancelGeocode()
        geocoder.reverseGeocodeLocation(location,
                                       preferredLocale: Locale(identifier: "zh_CN")) { [weak self] marks, _ in
            guard let self, let mark = marks?.first else { return }
            let name = Place.name(from: mark,
                                  lat: location.coordinate.latitude,
                                  lon: location.coordinate.longitude)
            DispatchQueue.main.async {
                self.spot.name = name
                self.save()
            }
        }
    }

    /// 「绍兴 · 越城」这种短名：市 + 区/县，去掉行政后缀
    static func name(from mark: CLPlacemark, lat: Double, lon: Double) -> String {
        func trim(_ s: String?) -> String? {
            guard var t = s, !t.isEmpty else { return nil }
            for suffix in ["市辖区", "自治县", "自治州", "地区", "市", "区", "县", "盟", "旗"] {
                if t.hasSuffix(suffix), t.count > suffix.count {
                    t = String(t.dropLast(suffix.count))
                    break
                }
            }
            return t.isEmpty ? nil : t
        }
        let city = trim(mark.locality) ?? trim(mark.administrativeArea) ?? trim(mark.name)
        let district = trim(mark.subLocality) ?? trim(mark.subAdministrativeArea)
        if let city, let district, city != district { return "\(city) · \(district)" }
        if let city { return city }
        return String(format: "%.2f°N %.2f°E", lat, lon)
    }

    /// UserDefaults 里可能是数字，也可能是字符串（手写 plist/调试写入），都认
    private static func number(_ any: Any?) -> Double? {
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String { return Double(s) }
        return nil
    }

    private func save() {
        UserDefaults.standard.set(["lat": spot.lat, "lon": spot.lon, "name": spot.name],
                                  forKey: "place.spot")
    }
}
