import IOKit
import IOKit.ps
import Foundation

enum Reader {
    static func read(includeFlow: Bool = false) -> Battery? {
        guard let values = internalBattery() else { return nil }
        let onAC: Bool?
        switch values[kIOPSPowerSourceStateKey] as? String {
        case kIOPSACPowerValue: onAC = true
        case kIOPSBatteryPowerValue: onAC = false
        default: onAC = nil
        }
        let flow = includeFlow ? registry(["Voltage", "InstantAmperage"]) : [:]
        return Battery(current: values[kIOPSCurrentCapacityKey] as? Int,
                       maximum: values[kIOPSMaxCapacityKey] as? Int,
                       onAC: onAC, charging: values[kIOPSIsChargingKey] as? Bool,
                       charged: values[kIOPSIsChargedKey] as? Bool,
                       emptyMinutes: values[kIOPSTimeToEmptyKey] as? Int,
                       fullMinutes: values[kIOPSTimeToFullChargeKey] as? Int,
                       millivolts: flow["Voltage"]?.intValue, milliamps: flow["InstantAmperage"]?.int64Value)
    }

    static func details() -> Details? {
        guard let values = internalBattery() else { return nil }
        let numbers = registry(["CycleCount", "DesignCapacity", "AppleRawMaxCapacity",
                                "NominalChargeCapacity", "Voltage", "Temperature"])
        var adapter: Int?
        if values[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue,
           let info = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any] {
            adapter = info[kIOPSPowerAdapterWattsKey] as? Int
        }
        return Details(cycles: numbers["CycleCount"]?.intValue,
                       designCapacity: numbers["DesignCapacity"]?.intValue,
                       fullCapacity: (numbers["AppleRawMaxCapacity"] ?? numbers["NominalChargeCapacity"])?.intValue,
                       millivolts: numbers["Voltage"]?.intValue,
                       health: values[kIOPSBatteryHealthKey] as? String,
                       healthCondition: values[kIOPSBatteryHealthConditionKey] as? String,
                       temperature: numbers["Temperature"]?.intValue,
                       adapterWatts: adapter)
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
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return [:] }
        defer { IOObjectRelease(service) }
        var result = [String: NSNumber]()
        for key in keys {
            result[key] = IORegistryEntryCreateCFProperty(service, key as CFString, nil, 0)?
                .takeRetainedValue() as? NSNumber
        }
        return result
    }
}
