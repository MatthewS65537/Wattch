import IOKit
import IOKit.ps
import Foundation

enum Reader {
    private static let flowKeys = ["Voltage", "InstantAmperage", "Amperage", "SystemLoad"]
    private static let detailKeys = ["CycleCount", "DesignCapacity", "AppleRawMaxCapacity",
                                     "NominalChargeCapacity", "MaxCapacity", "Voltage", "Temperature"]
    private static let lock = NSLock()
    private static var service: io_service_t = 0

    static func read(includeFlow: Bool = false) -> Battery? {
        snapshot(includeFlow: includeFlow, includeDetails: false).battery
    }

    static func details() -> Details? {
        snapshot(includeFlow: false, includeDetails: true).details
    }

    static func snapshot(includeFlow: Bool, includeDetails: Bool) -> (battery: Battery?, details: Details?) {
        let description = internalBattery()
        let values = description ?? [:]
        var keys = includeFlow ? flowKeys : []
        if includeDetails { keys += detailKeys.filter { !keys.contains($0) } }
        if description == nil {
            keys += ["BatteryInstalled", "CurrentCapacity", "MaxCapacity", "ExternalConnected", "IsCharging", "FullyCharged"]
        }
        let numbers = keys.isEmpty ? [:] : registry(keys)
        guard description != nil || (numbers["BatteryInstalled"]?.boolValue != false &&
              numbers["CurrentCapacity"] != nil && (numbers["MaxCapacity"]?.intValue ?? 0) > 0) else { return (nil, nil) }
        let onAC: Bool?
        switch values[kIOPSPowerSourceStateKey] as? String {
        case kIOPSACPowerValue: onAC = true
        case kIOPSBatteryPowerValue: onAC = false
        default: onAC = numbers["ExternalConnected"]?.boolValue
        }
        let voltage = [numbers["Voltage"], values["Voltage"] as? NSNumber].compactMap { $0?.intValue }
            .first { (5_000...25_000).contains($0) }
        func reading(_ current: Int64?) -> Battery {
            Battery(current: values[kIOPSCurrentCapacityKey] as? Int ?? numbers["CurrentCapacity"]?.intValue,
                              maximum: values[kIOPSMaxCapacityKey] as? Int ?? numbers["MaxCapacity"]?.intValue,
                              onAC: onAC, charging: values[kIOPSIsChargingKey] as? Bool ?? numbers["IsCharging"]?.boolValue,
                              charged: values[kIOPSIsChargedKey] as? Bool ?? numbers["FullyCharged"]?.boolValue,
                              emptyMinutes: values[kIOPSTimeToEmptyKey] as? Int,
                              fullMinutes: values[kIOPSTimeToFullChargeKey] as? Int,
                              millivolts: includeFlow ? voltage : nil, milliamps: current)
        }
        var battery = reading(nil)
        if includeFlow {
            battery.source = voltage == nil ? "No battery voltage" : "No valid battery current"
            for (name, number) in [("Instant", numbers["InstantAmperage"]), ("Average", numbers["Amperage"]),
                                   ("macOS", values["Amperage"] as? NSNumber)] {
                guard let current = Battery.signedCurrent(number?.int64Value) else { continue }
                let candidate = reading(current)
                guard candidate.watts != nil else { continue }
                battery = candidate
                battery.source = "\(name) · \(current) mA"
                break
            }
            battery.systemWatts = Battery.systemLoad(numbers["SystemLoad"]?.intValue)
        }
        guard includeDetails else { return (battery, nil) }
        var adapter: Int?
        if onAC == true, let info = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any] {
            adapter = info[kIOPSPowerAdapterWattsKey] as? Int
        }
        let full = ["AppleRawMaxCapacity", "NominalChargeCapacity", "MaxCapacity"]
            .compactMap { numbers[$0]?.intValue }.first { (500...40_000).contains($0) }
        let details = Details(cycles: numbers["CycleCount"]?.intValue ?? values["CycleCount"] as? Int,
                              designCapacity: numbers["DesignCapacity"]?.intValue,
                              fullCapacity: full,
                              millivolts: voltage,
                              health: values[kIOPSBatteryHealthKey] as? String,
                              healthCondition: values[kIOPSBatteryHealthConditionKey] as? String,
                              temperature: numbers["Temperature"]?.intValue,
                              adapterWatts: adapter)
        return (battery, details)
    }

    private static func internalBattery() -> [String: Any]? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else {
            return nil
        }
        for source in sources {
            guard let values = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue()
                    as? [String: Any],
                  (values[kIOPSTypeKey] as? String == kIOPSInternalBatteryType ||
                   values[kIOPSTransportTypeKey] as? String == kIOPSInternalType),
                  values[kIOPSIsPresentKey] as? Bool != false else { continue }
            return values
        }
        return nil
    }

    private static func registry(_ keys: [String]) -> [String: NSNumber] {
        lock.lock()
        defer { lock.unlock() }
        for attempt in 0..<2 {
            if service == 0 {
                service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
                guard service != 0 else { return [:] }
            }
            var result = [String: NSNumber]()
            for key in keys {
                if key == "SystemLoad" {
                    let data = IORegistryEntryCreateCFProperty(service, "PowerTelemetryData" as CFString, nil, 0)?
                        .takeRetainedValue() as? [String: Any]
                    result[key] = data?[key] as? NSNumber
                    continue
                }
                result[key] = IORegistryEntryCreateCFProperty(service, key as CFString, nil, 0)?
                    .takeRetainedValue() as? NSNumber
            }
            if keys.contains("Temperature"), result["Temperature"] == nil || result["DesignCapacity"] == nil {
                var properties: Unmanaged<CFMutableDictionary>?
                if IORegistryEntryCreateCFProperties(service, &properties, nil, 0) == KERN_SUCCESS,
                   let all = properties?.takeRetainedValue() as? [String: Any] {
                    for key in keys where result[key] == nil { result[key] = all[key] as? NSNumber }
                    let telemetry = all["PowerTelemetryData"] as? [String: Any]
                    result["SystemLoad"] = result["SystemLoad"] ?? telemetry?["SystemLoad"] as? NSNumber
                }
            }
            if keys.contains("DesignCapacity"), result["DesignCapacity"] == nil || result["CycleCount"] == nil,
               let data = IORegistryEntryCreateCFProperty(service, "BatteryData" as CFString, nil, 0)?
                .takeRetainedValue() as? [String: Any] {
                for key in ["DesignCapacity", "CycleCount", "NominalChargeCapacity"] where result[key] == nil {
                    result[key] = data[key] as? NSNumber
                }
            }
            if !result.isEmpty || attempt == 1 { return result }
            IOObjectRelease(service)
            service = 0
        }
        return [:]
    }
}
