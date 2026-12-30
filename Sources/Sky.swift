import Foundation

/// 当天日月数据：日出日落、月出月落、月相与照亮比例
struct SkyToday {
    var sunrise: Date?
    var sunset: Date?
    /// 月出可能落在昨天（比如傍晚月出之后才升起），这里保留真实时刻
    var moonrise: Date?
    var moonset: Date?
    /// 照亮比例 0…1
    var illumination: Double = 0
    /// 月相角（0 = 新月，180 = 满月）
    var phaseAngle: Double = 0
    var phaseName: String = ""
    var waxing: Bool = true
    /// 亮边方位角（位置角，从北天极向「东」量，度）：月相图标按它倾斜，才和真实天空一致
    var brightLimb: Double = 90

    static let empty = SkyToday()

    /// 绍兴（越城）。日月时刻都按这个点位算，误差一两分钟
    static let latitude = 30.0019
    static let longitude = 120.5832
}

enum Sky {
    // MARK: - 入口

    static func today(_ now: Date = Date(), calendar: Calendar = .current,
                      latitude: Double = SkyToday.latitude,
                      longitude: Double = SkyToday.longitude) -> SkyToday {
        let startOfDay = calendar.startOfDay(for: now)
        var sky = SkyToday()

        let sun = sunTimes(on: startOfDay, calendar: calendar, latitude: latitude, longitude: longitude)
        sky.sunrise = sun.rise
        sky.sunset = sun.set

        let moon = moonTimes(on: startOfDay, calendar: calendar, latitude: latitude, longitude: longitude)
        sky.moonrise = moon.rise
        sky.moonset = moon.set

        let phase = moonPhase(at: now)
        sky.illumination = phase.illumination
        sky.phaseAngle = phase.angle
        sky.phaseName = phase.name
        sky.waxing = phase.angle < 180
        sky.brightLimb = brightLimbAngle(at: now)
        return sky
    }

    // MARK: - 太阳

    /// NOAA 简化算法：日出日落（当地时间）。纬度/经度可传别处（潮汐图要算舟山的）
    static func sunTimes(on day: Date, calendar: Calendar,
                         latitude: Double = SkyToday.latitude,
                         longitude: Double = SkyToday.longitude) -> (rise: Date?, set: Date?) {
        let jd = julianDay(day)
        let t = (jd - 2451545.0) / 36525.0

        let l0 = fmod(280.46646 + t * (36000.76983 + t * 0.0003032), 360)
        let m = 357.52911 + t * (35999.05029 - t * 0.0001537)
        let e = 0.016708634 - t * (0.000042037 + t * 0.0000001267)
        let mRad = radians(m)

        let c = sin(mRad) * (1.914602 - t * (0.004817 + t * 0.000014))
            + sin(2 * mRad) * (0.019993 - t * 0.000101)
            + sin(3 * mRad) * 0.000289
        let trueLong = l0 + c
        let omega = 125.04 - 1934.136 * t
        let lambda = trueLong - 0.00569 - 0.00478 * sin(radians(omega))

        let meanObliq = 23 + (26 + (21.448 - t * (46.815 + t * (0.00059 - t * 0.001813))) / 60) / 60
        let obliq = meanObliq + 0.00256 * cos(radians(omega))

        let declination = degrees(asin(sin(radians(obliq)) * sin(radians(lambda))))

        let y = pow(tan(radians(obliq / 2)), 2)
        let eqTime = 4 * degrees(
            y * sin(2 * radians(l0))
            - 2 * e * sin(mRad)
            + 4 * e * y * sin(mRad) * cos(2 * radians(l0))
            - 0.5 * y * y * sin(4 * radians(l0))
            - 1.25 * e * e * sin(2 * mRad)
        )

        let zenith = 90.833
        let lat = latitude
        let cosH = (cos(radians(zenith)) - sin(radians(lat)) * sin(radians(declination)))
            / (cos(radians(lat)) * cos(radians(declination)))
        guard cosH >= -1, cosH <= 1 else { return (nil, nil) }
        let hourAngle = degrees(acos(cosH))

        let riseMinutesUTC = 720 - 4 * (longitude + hourAngle) - eqTime
        let setMinutesUTC = 720 - 4 * (longitude - hourAngle) - eqTime

        return (localDate(minutesUTC: riseMinutesUTC, on: day, calendar: calendar),
                localDate(minutesUTC: setMinutesUTC, on: day, calendar: calendar))
    }

    /// 太阳赤经/赤纬（度）
    static func sunEquatorial(at date: Date) -> (ra: Double, dec: Double) {
        let jd = julianDay(date)
        let t = (jd - 2451545.0) / 36525.0
        let l0 = fmod(280.46646 + t * (36000.76983 + t * 0.0003032), 360)
        let m = 357.52911 + t * (35999.05029 - 0.0001537)
        let mRad = radians(m)
        let c = sin(mRad) * (1.914602 - t * (0.004817 + t * 0.000014))
            + sin(2 * mRad) * (0.019993 - t * 0.000101)
            + sin(3 * mRad) * 0.000289
        let trueLong = l0 + c
        let omega = 125.04 - 1934.136 * t
        let lambda = trueLong - 0.00569 - 0.00478 * sin(radians(omega))
        let meanObliq = 23 + (26 + (21.448 - t * (46.815 + t * (0.00059 - t * 0.001813))) / 60) / 60
        let obliq = meanObliq + 0.00256 * cos(radians(omega))
        let dec = degrees(asin(sin(radians(obliq)) * sin(radians(lambda))))
        var ra = degrees(atan2(cos(radians(obliq)) * sin(radians(lambda)), cos(radians(lambda))))
        if ra < 0 { ra += 360 }
        return (ra, dec)
    }

    /// 太阳直射点（纬度、经度，东经为正）。菜单栏那颗昼夜地球就按它算晨昏线
    static func subsolarPoint(at date: Date) -> (lat: Double, lon: Double) {
        let (ra, dec) = sunEquatorial(at: date)
        var lon = ra - (localSiderealTime(at: date) - SkyToday.longitude)
        lon = fmod(lon + 540, 360) - 180
        return (dec, lon)
    }

    /// 太阳高度角（度），地平线以下为负
    static func sunAltitude(at date: Date) -> Double {
        let (ra, dec) = sunEquatorial(at: date)
        let hourAngle = radians(localSiderealTime(at: date) - ra)
        let lat = radians(SkyToday.latitude)
        let d = radians(dec)
        return degrees(asin(sin(lat) * sin(d) + cos(lat) * cos(d) * cos(hourAngle)))
    }

    // MARK: - 月亮

    /// 10 分钟步进扫一遍当天，找月亮高度穿过地平线的时刻
    static func moonTimes(on day: Date, calendar: Calendar,
                          latitude: Double = SkyToday.latitude,
                          longitude: Double = SkyToday.longitude) -> (rise: Date?, set: Date?) {
        let step: TimeInterval = 600
        let span: TimeInterval = 24 * 3600
        var previous: (date: Date, altitude: Double)?

        var rise: Date?
        var set: Date?
        var t: TimeInterval = -3600  // 往前多看一小时，避免凌晨月落漏掉

        while t <= span + 3600 {
            let date = day.addingTimeInterval(t)
            let alt = moonAltitude(at: date, latitude: latitude, longitude: longitude)
            if let prev = previous, alt != prev.altitude {
                // 地平线用 +0.125°（月亮视半径 + 折射）
                let crossedUp = prev.altitude < 0.125 && alt >= 0.125
                let crossedDown = prev.altitude > 0.125 && alt <= 0.125
                if crossedUp || crossedDown {
                    let hit = refine(prev: prev.date, next: date) {
                        moonAltitude(at: $0, latitude: latitude, longitude: longitude) - 0.125
                    }
                    if crossedUp, rise == nil, hit >= day { rise = hit }
                    if crossedDown, set == nil, hit >= day { set = hit }
                }
            }
            previous = (date, alt)
            t += step
        }
        return (rise, set)
    }

    /// 二分找到高度穿过 0.125° 的时刻
    private static func refine(prev: Date, next: Date, _ f: (Date) -> Double) -> Date {
        var lo = prev, hi = next
        var fLo = f(lo)
        for _ in 0..<20 {
            let mid = lo.addingTimeInterval(hi.timeIntervalSince(lo) / 2)
            let fMid = f(mid)
            if (fLo < 0 && fMid < 0) || (fLo > 0 && fMid > 0) {
                lo = mid
                fLo = fMid
            } else {
                hi = mid
            }
        }
        return lo.addingTimeInterval(hi.timeIntervalSince(lo) / 2)
    }

    /// 月亮高度角（度）
    static func moonAltitude(at date: Date,
                             latitude: Double = SkyToday.latitude,
                             longitude: Double = SkyToday.longitude) -> Double {
        let eq = moonEquatorial(at: date)
        let lst = localSiderealTime(at: date, longitude: longitude)
        let hourAngle = lst - eq.ra
        let lat = radians(latitude)
        let dec = radians(eq.dec)
        let h = radians(hourAngle)
        let sinAlt = sin(lat) * sin(dec) + cos(lat) * cos(dec) * cos(h)
        return degrees(asin(max(-1, min(1, sinAlt))))
    }

    /// 月球赤经赤纬（Meeus 低精度简化）
    static func moonEquatorial(at date: Date) -> (ra: Double, dec: Double) {
        let t = (julianDay(date) - 2451545.0) / 36525.0
        let lp = 218.316 + 481267.881 * t
        let m = 134.963 + 477198.867 * t      // 月亮平近点角
        let ms = 357.529 + 35999.050 * t      // 太阳平近点角
        let f = 93.272 + 483202.017 * t       // 升交点角距
        let d = 297.850 + 445267.111 * t      // 日月平距角

        let lambda = lp
            + 6.289 * sin(radians(m))
            + 1.274 * sin(radians(2 * d - m))
            + 0.658 * sin(radians(2 * d))
            + 0.214 * sin(radians(2 * m))
            - 0.186 * sin(radians(ms))
            - 0.114 * sin(radians(2 * f))

        let beta = 5.128 * sin(radians(f))
            + 0.281 * sin(radians(m + f))
            - 0.278 * sin(radians(f - m))
            - 0.173 * sin(radians(2 * d - f))

        let obliq = 23.4397
        let lambdaR = radians(lambda)
        let betaR = radians(beta)
        let obliqR = radians(obliq)

        let sinDec = sin(betaR) * cos(obliqR) + cos(betaR) * sin(obliqR) * sin(lambdaR)
        let dec = degrees(asin(sinDec))
        var ra = degrees(atan2(sin(lambdaR) * cos(obliqR) - tan(betaR) * sin(obliqR),
                               cos(lambdaR)))
        if ra < 0 { ra += 360 }
        return (ra, dec)
    }

    /// 亮边方位角：亮面中心的方向，0…360，按「天顶朝上」算——就是抬头看到的样子。
    ///
    /// 分两步：
    /// 1. 先算相对北天极的 position angle of the bright limb（标准天文量，指向太阳那侧）；
    /// 2. 再减掉视差角 q，把「北在上」换成「天顶在上」。
    /// 少了第 2 步，画出来的月亮会歪十几到几十度——苹果天气的月相是按抬头看到的方向摆的，
    /// 这就是之前两边对不上的根源。
    static func brightLimbAngle(at date: Date,
                                latitude: Double = SkyToday.latitude,
                                longitude: Double = SkyToday.longitude) -> Double {
        let moon = moonEquatorial(at: date)
        let sun = sunEquatorial(at: date)
        let dra = radians(sun.ra - moon.ra)
        let ds = radians(sun.dec)
        let dm = radians(moon.dec)
        let chi = degrees(atan2(cos(ds) * sin(dra),
                                sin(ds) * cos(dm) - cos(ds) * sin(dm) * cos(dra)))

        // 视差角 q：北天极方向和天顶方向在这个天体处的夹角
        let lst = localSiderealTime(at: date, longitude: longitude)
        var hourAngle = (lst - moon.ra).truncatingRemainder(dividingBy: 360)
        if hourAngle > 180 { hourAngle -= 360 }
        if hourAngle < -180 { hourAngle += 360 }
        let phi = radians(latitude)
        let h = radians(hourAngle)
        let q = degrees(atan2(sin(h),
                              tan(phi) * cos(dm) - sin(dm) * cos(h)))

        var value = fmod(chi - q, 360)
        if value < 0 { value += 360 }
        return value
    }

    /// 月相：照亮比例、相位角（0 新月 … 180 满月 … 360 又回到新月）
    static func moonPhase(at date: Date) -> (illumination: Double, angle: Double, name: String) {
        let t = (julianDay(date) - 2451545.0) / 36525.0
        let lp = 218.316 + 481267.881 * t
        let m = 134.963 + 477198.867 * t
        let ms = 357.529 + 35999.050 * t
        let f = 93.272 + 483202.017 * t
        let d = 297.850 + 445267.111 * t

        let moonLong = lp
            + 6.289 * sin(radians(m))
            + 1.274 * sin(radians(2 * d - m))
            + 0.658 * sin(radians(2 * d))
            + 0.214 * sin(radians(2 * m))
            - 0.186 * sin(radians(ms))
            - 0.114 * sin(radians(2 * f))

        let sunLong = 280.46646 + 36000.76983 * t + 0.0003032 * t * t
            + 1.914602 * sin(radians(ms)) + 0.019993 * sin(radians(2 * ms))

        var elong = fmod(moonLong - sunLong, 360)
        if elong < 0 { elong += 360 }

        let illumination = (1 - cos(radians(elong))) / 2

        let name: String
        switch elong {
        case ..<11.25: name = "新月"
        case ..<78.75: name = "娥眉月"
        case ..<101.25: name = "上弦月"
        case ..<168.75: name = "盈凸月"
        case ..<191.25: name = "满月"
        case ..<258.75: name = "亏凸月"
        case ..<281.25: name = "下弦月"
        case ..<348.75: name = "残月"
        default: name = "新月"
        }
        return (illumination, elong, name)
    }

    // MARK: - 基础换算

    static func julianDay(_ date: Date) -> Double {
        date.timeIntervalSince1970 / 86400.0 + 2440587.5
    }

    /// 本地恒星时（度）
    private static func localSiderealTime(at date: Date,
                                          longitude: Double = SkyToday.longitude) -> Double {
        let jd = julianDay(date)
        let t = (jd - 2451545.0) / 36525.0
        var gmst = 280.46061837 + 360.98564736629 * (jd - 2451545.0)
            + 0.000387933 * t * t
        gmst = fmod(gmst, 360)
        if gmst < 0 { gmst += 360 }
        var lst = gmst + longitude
        lst = fmod(lst, 360)
        if lst < 0 { lst += 360 }
        return lst
    }

    /// 世界时分钟数 → 本地时刻（当天零点 + 世界时分钟 + 时区偏移，跨零点时自动落到前后一天）
    private static func localDate(minutesUTC: Double, on day: Date, calendar: Calendar) -> Date? {
        let offsetMinutes = Double(calendar.timeZone.secondsFromGMT(for: day)) / 60
        var m = minutesUTC + offsetMinutes
        if m < -720 { m += 1440 }
        if m > 2160 { m -= 1440 }
        return day.addingTimeInterval(m * 60)
    }

    private static func radians(_ deg: Double) -> Double { deg * .pi / 180 }
    private static func degrees(_ rad: Double) -> Double { rad * 180 / .pi }
}
