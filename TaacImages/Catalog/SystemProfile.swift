import Foundation

/// The hardware facts that decide which models suit this Mac.
struct SystemProfile: Equatable {
    let chip: String
    let memoryGB: Int

    static var current: SystemProfile {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var name = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("machdep.cpu.brand_string", &name, &size, nil, 0)
        return SystemProfile(
            chip: String(cString: name),
            memoryGB: Int(ProcessInfo.processInfo.physicalMemory / 1_073_741_824)
        )
    }
}
