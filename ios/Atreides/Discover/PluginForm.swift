import SwiftUI

/// The filters or settings a plugin offers.
struct PluginForm: View {
    let fields: [PluginField]
    @Binding var values: [String: JSON]

    var body: some View {
        ForEach(fields) { field in
            switch field.type {
            case "Switch":
                Toggle(field.title, isOn: Binding(get: { value(field) == .flag(true) }, set: { values[field.key] = .flag($0) }))
            case "Picker", "Select":
                Picker(field.title, selection: Binding(get: { value(field) ?? .null }, set: { values[field.key] = $0 })) {
                    ForEach(field.options ?? [], id: \.self) { Text($0.label ?? $0.value?.string ?? "").tag($0.value ?? .null) }
                }
            case "Checkbox", "CheckboxGroup":
                DisclosureGroup(field.title) {
                    ForEach(field.options ?? [], id: \.self) { option in
                        Toggle(option.label ?? "", isOn: Binding(
                            get: { value(field)?.strings.contains(option.value?.string ?? "") == true },
                            set: { isOn in
                                let others = (value(field)?.strings ?? []).filter { $0 != option.value?.string }
                                values[field.key] = .list((others + (isOn ? [option.value?.string ?? ""] : [])).map(JSON.text))
                            }
                        ))
                    }
                }
            case "XCheckbox":
                DisclosureGroup(field.title) { ForEach(field.options ?? [], id: \.self) { excludable($0, field) } }
            case "MultiText":
                TextField(field.title, text: Binding(
                    get: { value(field)?.strings.joined(separator: ", ") ?? "" },
                    set: { values[field.key] = .list($0.split(separator: ",").map { .text($0.trimmingCharacters(in: .whitespaces)) }) }
                ))
            default:
                TextField(field.title, text: Binding(get: { value(field)?.string ?? "" }, set: { values[field.key] = .text($0) }))
                    .textInputAutocapitalization(.never)
            }
        }
    }

    private func value(_ field: PluginField) -> JSON? { values[field.key] ?? field.value }

    private func excludable(_ option: PluginField.Option, _ field: PluginField) -> some View {
        let name = option.value?.string ?? ""
        let included = value(field)?["include"]?.strings ?? []
        let excluded = value(field)?["exclude"]?.strings ?? []
        let state = included.contains(name) ? "Include" : excluded.contains(name) ? "Exclude" : "Any"
        return Picker(option.label ?? name, selection: Binding(get: { state }, set: { chosen in
            values[field.key] = .object([
                "include": .list((included.filter { $0 != name } + (chosen == "Include" ? [name] : [])).map(JSON.text)),
                "exclude": .list((excluded.filter { $0 != name } + (chosen == "Exclude" ? [name] : [])).map(JSON.text)),
            ])
        })) {
            ForEach(["Any", "Include", "Exclude"], id: \.self) { Text($0) }
        }
    }
}
