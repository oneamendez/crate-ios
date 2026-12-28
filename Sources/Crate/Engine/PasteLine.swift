// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

enum PasteLine {
    static func validated(_ input: String) -> String? {
        let line = input.trimmingCharacters(in: .newlines)
        guard !line.isEmpty, line.utf8.count <= 4096,
              !line.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0)
              }) else { return nil }
        return line
    }
}
