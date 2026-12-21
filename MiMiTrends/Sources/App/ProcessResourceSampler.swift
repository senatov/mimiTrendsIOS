#if os(macOS)
import Darwin
import Foundation
import Observation

struct ProcessResourceSample: Sendable {
    let footprintBytes: UInt64
    let compressedBytes: UInt64
    let threadCount: Int
}

enum ProcessResourceSampler {
    static func memory() -> ProcessResourceSample {
        var vmInfo = task_vm_info_data_t()
        var vmCount = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let vmStatus = withUnsafeMutablePointer(to: &vmInfo) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(vmCount)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &vmCount)
            }
        }
        return ProcessResourceSample(
            footprintBytes: vmStatus == KERN_SUCCESS ? UInt64(vmInfo.phys_footprint) : 0,
            compressedBytes: vmStatus == KERN_SUCCESS ? UInt64(vmInfo.compressed) : 0,
            threadCount: 0
        )
    }

    static func threads() -> ProcessResourceSample {
        var processInfo = proc_taskinfo()
        let processInfoSize = Int32(MemoryLayout<proc_taskinfo>.size)
        let processStatus = proc_pidinfo(getpid(), PROC_PIDTASKINFO, 0, &processInfo, processInfoSize)
        return ProcessResourceSample(
            footprintBytes: 0, compressedBytes: 0,
            threadCount: processStatus == processInfoSize ? Int(processInfo.pti_threadnum) : 0
        )
    }
}

@MainActor
@Observable
final class RadarResourceHistory {
    private(set) var memory: [MemoryGraphSample] = []
    private(set) var threads: [ThreadGraphSample] = []
    private(set) var footprint = "— MB"
    private(set) var compressed = "0 MB"
    private(set) var count = "—"

    func record(_ sample: ProcessResourceSample, sampleThreads: Bool, delayed: Bool) {
        if sample.footprintBytes > 0 {
            let bytes = min(sample.compressedBytes, sample.footprintBytes)
            footprint = label(sample.footprintBytes)
            compressed = label(bytes)
            memory.append(MemoryGraphSample(footprint: Double(sample.footprintBytes) / 1_048_576,
                                            compressed: Double(bytes) / 1_048_576))
            if memory.count > ResourceChartScale.capacity { memory.removeFirst() }
        }
        if sampleThreads && sample.threadCount > 0 {
            count = String(sample.threadCount)
            threads.append(ThreadGraphSample(count: Double(sample.threadCount), wasDelayed: delayed))
            if threads.count > ResourceChartScale.capacity { threads.removeFirst() }
        }
    }

    private func label(_ bytes: UInt64) -> String {
        if bytes > 0 && bytes < 1_048_576 { return "\((bytes + 1023) / 1024) KB" }
        return "\((bytes + 524_288) / 1_048_576) MB"
    }
}

#endif
