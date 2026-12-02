// Copyright 2026 jinlongliao
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// 从对象动作菜单打开，显示 HEAD 信息并预填可修改的 OSS 元数据。
struct ObjectPropertiesView: View {
    @Environment(\.dismiss) private var dismiss
    let storage: any ObjectStorage
    let bucket: StorageBucket
    let key: String
    @State private var properties: ObjectProperties?
    @State private var fields: [String: String] = [:]
    @State private var custom = ""
    @State private var errorMessage = ""
    @State private var editing = false
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                Text(key).textSelection(.enabled)
                if let properties {
                    if editing {
                        Section(appText("下载响应头")) {
                            ForEach(ObjectProperties.editableHeaders, id: \.self) { name in
                                TextField(name, text: Binding(
                                    get: { fields[name, default: ""] },
                                    set: { fields[name] = $0 }
                                )).autocorrectionDisabled()
                            }
                        }
                        Section(appText("自定义元数据")) {
                            TextField(appText("每行一个键=值"), text: $custom, axis: .vertical)
                                .autocorrectionDisabled()
                        }
                    } else {
                        Section(appText("文件信息")) {
                            LabeledContent("ETag", value: properties.headers["etag"] ?? "—")
                            if let acl = properties.acl { LabeledContent("ACL", value: acl) }
                            if !properties.canEdit { Text(appText("此对象不支持编辑元数据")).foregroundStyle(.secondary) }
                        }
                        Section(appText("下载响应头")) {
                            ForEach(properties.headers.keys.sorted(), id: \.self) { name in
                                LabeledContent(name, value: properties.headers[name, default: ""])
                            }
                        }
                        if !properties.custom.isEmpty {
                            Section(appText("自定义元数据")) {
                                ForEach(properties.custom.keys.sorted(), id: \.self) { name in
                                    LabeledContent(name, value: properties.custom[name, default: ""])
                                }
                            }
                        }
                    }
                } else if errorMessage.isEmpty {
                    ProgressView()
                }
                if !errorMessage.isEmpty { Text(errorMessage).foregroundStyle(.red) }
            }
            .textSelection(.enabled)
            .disabled(saving)
            .navigationTitle(appText("文件信息"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(appText("关闭")) { dismiss() }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if let properties, properties.canEdit {
                        Button(appText(editing ? "保存" : "编辑")) {
                            if editing { saveProperties(baseline: properties) }
                            else {
                                fields = properties.headers.filter { ObjectProperties.editableHeaders.contains($0.key) }
                                custom = properties.custom.keys.sorted().map {
                                    $0 + "=" + properties.custom[$0, default: ""]
                                }.joined(separator: "\n")
                                editing = true
                            }
                        }.disabled(saving)
                    }
                }
            }
        }
        .interactiveDismissDisabled(saving)
        .task { await loadProperties() }
        #if os(macOS)
        .frame(minWidth: 560, minHeight: 440)
        #endif
    }

    /// 保存后重新读取服务端值，区分写入错误和后续读取失败。
    private func loadProperties() async {
        do {
            properties = try await storage.objectProperties(bucket: bucket, key: key)
            errorMessage = ""
        } catch {
            errorMessage = appText("无法读取文件信息") + "\n" + error.localizedDescription
        }
    }

    /// 只提交标准响应头及用户显式填写的自定义键值。
    private func saveProperties(baseline: ObjectProperties) {
        guard let metadata = parseCustomObjectProperties(custom) else {
            errorMessage = appText("自定义元数据键无效或重复")
            return
        }
        let values = fields.filter { !$0.value.isEmpty }
        guard (Array(values.values) + Array(metadata.values)).allSatisfy({
            !$0.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
        }) else {
            errorMessage = appText("响应头不能含控制字符")
            return
        }
        let original = baseline.headers.filter { ObjectProperties.editableHeaders.contains($0.key) && !$0.value.isEmpty }
        if values == original, metadata == baseline.custom {
            editing = false
            errorMessage = ""
            return
        }
        saving = true
        errorMessage = ""
        Task {
            defer { saving = false }
            do {
                try await storage.updateObjectProperties(
                    bucket: bucket, key: key, baseline: baseline, fields: values, custom: metadata
                )
                editing = false
                properties = nil
                await loadProperties()
            } catch { errorMessage = error.localizedDescription }
        }
    }
}

/// 自定义元数据每行只拆第一个等号；拒绝重复键，防止写回时覆盖前一个输入。
func parseCustomObjectProperties(_ text: String) -> [String: String]? {
    var metadata: [String: String] = [:]
    for line in text.split(separator: "\n") {
        let pair = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        guard pair.count == 2 else {
            return nil
        }
        let name = pair[0].lowercased()
        guard !name.isEmpty, name.utf8.allSatisfy({
            (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
        }), metadata[name] == nil else {
            return nil
        }
        metadata[name] = String(pair[1])
    }
    return metadata
}
