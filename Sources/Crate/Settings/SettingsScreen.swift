// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

/// JIT, memory, graphics, logs and the licenses.
struct SettingsScreen: View {
    @Environment(JITSession.self) private var jit

    @AppStorage(SettingsKey.jitMethod) private var jitMethod = JITMethod.standard.rawValue
    @AppStorage(SettingsKey.jitAtLaunch) private var jitAtLaunch = true
    @AppStorage(SettingsKey.codeRegionMB) private var codeRegionMB = CodeRegion.standard
    @AppStorage(SettingsKey.logsEnabled) private var logsEnabled = true
    @AppStorage(SettingsKey.logsTrackMemory) private var trackMemory = true
    @AppStorage(SettingsKey.vulkanDriver) private var vulkanDriver = VulkanDriver.kosmicKrisp.rawValue

    @State private var memory = MemoryReport()
    @State private var logURL: URL?
    @ScaledMetric(relativeTo: .body) private var statusDotSize = 9

    var body: some View {
        NavigationStack {
            Form {
                jitSection
                memorySection
                graphicsSection
                logsSection
                aboutSection
            }
            .navigationTitle("Settings")
            .task { await refreshMemory() }
            .onAppear { logURL = logsEnabled ? LogExport.prepare() : nil }
        }
    }

    // MARK: - JIT

    private var jitSection: some View {
        Section {
            LabeledContent("Status") {
                HStack(spacing: 6) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: statusDotSize, height: statusDotSize)
                    Text(statusText)
                }
            }
            if !jit.isOn {
                Button {
                    Task { await jit.turnOn(JITMethod(rawValue: jitMethod) ?? .standard) }
                } label: {
                    HStack {
                        Label("Turn On JIT", systemImage: "bolt.fill")
                        if jit.isTurningOn {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(jit.isTurningOn || jit.state == .checking || jit.state == .off(.notEligible))
            }
            Picker("Method", selection: $jitMethod) {
                ForEach(JITMethod.allCases) { method in
                    Text(method.title).tag(method.rawValue)
                }
            }
            .pickerStyle(.menu)
            if selectedMethod == .builtInStikJIT {
                Button {
                    jit.showingSetup = true
                } label: {
                    LabeledContent {
                        Text(jit.isPaired ? String(localized: "Paired") : String(localized: "Not Set Up"))
                    } label: {
                        Label("Set Up JIT", systemImage: "checklist")
                    }
                }
            }
            Toggle("Turn on JIT when crate opens", isOn: $jitAtLaunch)
            Picker("Code region", selection: $codeRegionMB) {
                ForEach(CodeRegion.choices, id: \.self) { mb in
                    Text("\(mb) MB").tag(mb)
                }
            }
            .pickerStyle(.menu)
        } header: {
            Text("JIT")
        } footer: {
            Text(jitFooter)
        }
    }

    private var statusText: String {
        switch jit.state {
        case .checking: String(localized: "Checking…")
        case .on(let mb): String(localized: "On, \(mb) MB code region")
        case .off where jit.isOn: String(localized: "Pretending On")
        case .off: String(localized: "Off")
        case .failed: String(localized: "Didn't Work")
        }
    }

    private var statusColor: Color {
        switch jit.state {
        case .on: .green
        case .failed: .orange
        case .off where jit.isOn: .green
        case .checking, .off: .gray
        }
    }

    private var selectedMethod: JITMethod {
        JITMethod(rawValue: jitMethod) ?? .standard
    }

    private var jitFooter: String {
        var parts: [String] = []
        if let problem = jit.problem { parts.append(problem) }
        switch selectedMethod {
        case .builtInStikJIT:
            parts.append(String(localized: "Built-in StikJIT needs this iPhone paired with crate and LocalDevVPN connected. Set Up JIT walks through both."))
        case .stikDebug:
            parts.append(String(localized: "StikDebug opens, asks you to confirm, then brings you back to crate."))
        }
        parts.append(String(localized: "crate needs JIT to run a VM. The code region is the memory set aside for translated code, claimed once per launch, so a change applies the next time crate opens."))
        return parts.joined(separator: "\n\n")
    }

    // MARK: - Memory

    private var memorySection: some View {
        Section {
            LabeledContent("Increased limit",
                           value: memory.hasIncreasedLimit ? String(localized: "Yes") : String(localized: "No"))
            LabeledContent("Memory limit") {
                Text(memory.limit.map { Format.memory($0) } ?? String(localized: "Not reported"))
                    .monospacedDigit()
            }
            LabeledContent("Available memory") {
                Text(memory.available.map { Format.memory($0, decimals: 2) } ?? String(localized: "Not reported"))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            LabeledContent("Total memory") {
                Text(Format.memory(memory.physical))
                    .monospacedDigit()
            }
        } header: {
            Text("Memory")
        } footer: {
            Text(memoryFooter)
        }
    }

    private var memoryFooter: String {
        if memory.available == nil {
            return String(localized: "The Simulator has no memory limit, so iOS reports nothing here. On an iPhone these come from iOS and update every few seconds.")
        }
        return String(localized: "A VM's memory comes out of the available memory, up to the limit iOS sets. The increased-memory-limit entitlement raises the limit.")
    }

    /// Re-reads the figures every few seconds while Settings is on screen.
    private func refreshMemory() async {
        while !Task.isCancelled {
            withAnimation { memory = MemoryReport() }
            try? await Task.sleep(for: .seconds(3))
        }
    }

    // MARK: - Graphics

    /// KosmicKrisp, unless this build lacks it or the GPU can't run it.
    private var graphicsSection: some View {
        let inBuild = VulkanDriver.kosmicKrispPath != nil
        let available = inBuild && VulkanDriver.gpuRunsKosmicKrisp
        return Section {
            if available {
                Picker("Vulkan driver", selection: $vulkanDriver) {
                    ForEach(VulkanDriver.allCases) { driver in
                        Text(driver.name).tag(driver.rawValue)
                    }
                }
            } else {
                LabeledContent("Vulkan driver", value: VulkanDriver.moltenVK.name)
            }
        } header: {
            Text("Graphics")
        } footer: {
            Text(available
                 ? String(localized: "What runs the VMs' Vulkan apps on the GPU. KosmicKrisp runs more of them, Blender among them, and hands their frames straight to the desktop. MoltenVK is there in case an app misbehaves on KosmicKrisp. A change applies the next time crate opens.")
                 : inBuild
                 ? String(localized: "The VMs' Vulkan apps run on MoltenVK: KosmicKrisp needs a GPU with Metal 4.")
                 : String(localized: "The VMs' Vulkan apps run on MoltenVK: this build of crate doesn't include KosmicKrisp."))
        }
    }

    // MARK: - Logs

    private var logsSection: some View {
        Section {
            Toggle("Collect Logs", isOn: $logsEnabled)
                .onChange(of: logsEnabled) { _, on in
                    AppLog.setEnabled(on)
                    logURL = on ? LogExport.prepare() : nil
                }
            Toggle("Track Memory Use", isOn: $trackMemory)
                .disabled(!logsEnabled)
            if let logURL {
                ShareLink(item: logURL) {
                    Label("Export Logs", systemImage: "square.and.arrow.up")
                }
            }
        } header: {
            Text("Logs")
        } footer: {
            Text(logsFooter)
        }
    }

    private var logsFooter: String {
        guard logsEnabled else {
            return String(localized: "crate isn't logging, and has deleted its logs.")
        }
        var text = String(localized: "crate logs what it and the VM engine do, this launch and the last, so Export Logs can share them for a bug report.")
        if trackMemory {
            text += String(localized: " Track Memory Use adds crate's memory use every \(MemoryLog.interval) seconds while a VM runs, about 40 KB an hour, so the log shows if iOS closed crate for using too much.")
        }
        return text
    }

    // MARK: - About

    private var aboutSection: some View {
        Section {
            NavigationLink("Acknowledgements") { AcknowledgementsScreen() }
        } header: {
            Text("About")
        } footer: {
            Text("crate is open source under the MPL-2.0, and carries code from other projects under their own licenses.")
        }
    }
}
