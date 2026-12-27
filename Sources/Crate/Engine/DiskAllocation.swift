// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Darwin
import Foundation

/// One snapshot of the sparse image. This measures the blocks attributed to
/// disk.img, not free space in Linux or a prediction of what deletion frees.
struct DiskAllocation {
    let allocated: Int64
    let capacity: Int64

    init?(at url: URL) {
        var info = stat()
        guard url.isFileURL, lstat(url.path, &info) == 0,
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              info.st_size > 0, info.st_blocks >= 0 else { return nil }
        // Darwin counts st_blocks in 512-byte units regardless of st_blksize.
        let (bytes, overflow) = Int64(info.st_blocks).multipliedReportingOverflow(by: 512)
        guard !overflow else { return nil }
        allocated = bytes
        capacity = Int64(info.st_size)
    }

    /// Keep a small allocation visible even for a large disk.
    private func size(_ bytes: Int64) -> String {
        if bytes < 1 << 30 {
            return "\((Double(bytes) / 1_048_576).formatted(.number.precision(.fractionLength(0...1)))) MiB"
        }
        return "\((Double(bytes) / 1_073_741_824).formatted(.number.precision(.fractionLength(0...2)))) GiB"
    }

    var allocatedLabel: String { size(allocated) }
    var label: String { "\(size(allocated)) / \(size(capacity))" }
}
