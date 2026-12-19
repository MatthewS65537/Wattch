import IOKit
import IOKit.ps
import Foundation

enum Reader {
    static func read(includeFlow: Bool = false) -> Battery? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else {
            return nil
        }
        for source in sources {
            guard let values = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue()
                    as? [String: Any],
                  values[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  values[kIOPSIsPresentKey] as? Bool != false else { continue }
            let onAC: Bool?
            switch values[kIOPSPowerSourceStateKey] as? String {
            case kIOPSACPowerValue: onAC = true
            case kIOPSBatteryPowerValue: onAC = false
            default: onAC = nil
            }
            let flow = includeFlow ? readFlow() : nil
            return Battery(current: values[kIOPSCurrentCapacityKey] as? Int,
                           maximum: values[kIOPSMaxCapacityKey] as? Int,
                           onAC: onAC, charging: values[kIOPSIsChargingKey] as? Bool,
                           charged: values[kIOPSIsChargedKey] as? Bool,
                           emptyMinutes: values[kIOPSTimeToEmptyKey] as? Int,
                           fullMinutes: values[kIOPSTimeToFullChargeKey] as? Int,
                           millivolts: flow?.0, milliamps: flow?.1)
        }
        return nil
    }

    private static func readFlow() -> (Int, Int64)? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        func number(_ key: String) -> NSNumber? {
            IORegistryEntryCreateCFProperty(service, key as CFString, nil, 0)?.takeRetainedValue() as? NSNumber
        }
        guard let voltage = number("Voltage"), let current = number("InstantAmperage") else { return nil }
        return (voltage.intValue, current.int64Value)
    }
}
