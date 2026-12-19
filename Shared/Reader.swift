import IOKit
import IOKit.ps
import Foundation

enum Reader {
    private static let flowKeys = ["Voltage", "InstantAmperage"]
    private static let detailKeys = ["CycleCount", "DesignCapacity", "AppleRawMaxCapacity",
                                     "NominalChargeCapacity", "Voltage", "Temperature"]
    private static let lock = NSLock()
    private static var service: io_service_t = 0

    static func read(includeFlow: Bool = false) -> Battery? {
        snapshot(includeFlow: includeFlow, includeDetails: false).battery
    }

    static func details() -> Details? {
        snapshot(includeFlow: false, includeDetails: true).details
    }

    static func snapshot(includeFlow: Bool, includeDetails: Bool) -> (battery: Battery?, details: Details?) {
        guard let values = internalBattery() else { return (nil, nil) }
        let onAC: Bool?
        switch values[kIOPSPowerSourceStateKey] as? String {
        case kIOPSACPowerValue: onAC = true
        case kIOPSBatteryPowerValue: onAC = false
        default: onAC = nil
        }
        var keys = includeFlow ? flowKeys : []
        if includeDetails { keys += detailKeys.filter { !keys.contains($0) } }
        let numbers = keys.isEmpty ? [:] : registry(keys)
        let battery = Battery(current: values[kIOPSCurrentCapacityKey] as? Int,
                              maximum: values[kIOPSMaxCapacityKey] as? Int,
                              onAC: onAC, charging: values[kIOPSIsChargingKey] as? Bool,
                              charged: values[kIOPSIsChargedKey] as? Bool,
                              emptyMinutes: values[kIOPSTimeToEmptyKey] as? Int,
                              fullMinutes: values[kIOPSTimeToFullChargeKey] as? Int,
                              millivolts: includeFlow ? numbers["Voltage"]?.intValue : nil,
                              milliamps: numbers["InstantAmperage"]?.int64Value)
        guard includeDetails else { return (battery, nil) }
        var adapter: Int?
        if onAC == true, let info = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any] {
            adapter = info[kIOPSPowerAdapterWattsKey] as? Int
        }
        let details = Details(cycles: numbers["CycleCount"]?.intValue,
                              designCapacity: numbers["DesignCapacity"]?.intValue,
                              fullCapacity: (numbers["AppleRawMaxCapacity"] ?? numbers["NominalChargeCapacity"])?.intValue,
                              millivolts: numbers["Voltage"]?.intValue,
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
                  values[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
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
                result[key] = IORegistryEntryCreateCFProperty(service, key as CFString, nil, 0)?
                    .takeRetainedValue() as? NSNumber
            }
            if !result.isEmpty || attempt == 1 { return result }
            IOObjectRelease(service)
            service = 0
        }
        return [:]
    }
}
