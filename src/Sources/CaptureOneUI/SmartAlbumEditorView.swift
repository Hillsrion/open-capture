import SwiftUI
import AppCoreShared
import DataCore

public struct SmartAlbumEditorView: View {
    private let collection: CollectionBase
    private let session: SessionBase
    private let onDismiss: () -> Void
    private let hasUnsupportedCriteria: Bool

    @State private var name: String
    @State private var criteria: SmartAlbumCriteria
    @State private var saveError: String?

    public init(collection: CollectionBase, session: SessionBase, onDismiss: @escaping () -> Void) {
        self.collection = collection
        self.session = session
        self.onDismiss = onDismiss
        let smart = collection as? MOSmartCollection
        let editableCriteria = smart?.albumCriteria ?? smart?.predicate
            .flatMap(CaptureOneSmartCriteriaParser.xml(from:))
            .flatMap(CaptureOneSmartCriteriaParser.criteria(from:))
        hasUnsupportedCriteria = editableCriteria == nil
        _name = State(initialValue: collection.name ?? "New Smart Album")
        _criteria = State(initialValue: editableCriteria ?? SmartAlbumCriteria())
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Edit Smart Album").font(.headline)
            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)

            if hasUnsupportedCriteria {
                Text("This Smart Album uses criteria that cannot be edited safely yet.")
                    .foregroundStyle(.secondary)
            } else {
                criteriaEditor
            }

            if let saveError {
                Text(saveError).foregroundStyle(.red).font(.caption)
            }

            HStack {
                Spacer()
                Button("Cancel", action: onDismiss).keyboardShortcut(.cancelAction)
                Button("Save", action: saveChanges)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(hasUnsupportedCriteria || !criteria.isValid || trimmedName.isEmpty || session.readOnly)
            }
        }
        .padding(20)
        .frame(width: 610)
    }

    private var criteriaEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            if criteria.groups.isEmpty {
                Text("All images").foregroundStyle(.secondary)
            } else {
                Picker("Match groups", selection: $criteria.join) {
                    Text("All").tag(SmartAlbumCriteria.Join.all)
                    Text("Any").tag(SmartAlbumCriteria.Join.any)
                }
                .pickerStyle(.segmented)
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach($criteria.groups) { $group in
                            GroupBox {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        Picker("Match rules", selection: $group.join) {
                                            Text("All").tag(SmartAlbumCriteria.Join.all)
                                            Text("Any").tag(SmartAlbumCriteria.Join.any)
                                        }
                                        Spacer()
                                        Button("Remove Group", role: .destructive) {
                                            criteria.groups.removeAll { $0.id == group.id }
                                        }
                                        .help("Remove this group and its rules")
                                    }
                                    ForEach($group.rules) { $rule in
                                        HStack {
                                            SmartAlbumRuleView(rule: $rule)
                                            Button {
                                                group.rules.removeAll { $0.id == rule.id }
                                            } label: {
                                                Image(systemName: "minus.circle")
                                            }
                                            .buttonStyle(.borderless)
                                            .accessibilityLabel("Remove Rule")
                                        }
                                    }
                                    Button("Add Rule") { group.rules.append(.init()) }
                                }
                            }
                        }
                    }
                }
                .frame(maxHeight: 310)
            }
            Button("Add Group") { criteria.groups.append(.init()) }
        }
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func saveChanges() {
        guard !trimmedName.isEmpty, !session.readOnly, !hasUnsupportedCriteria,
              let smart = collection as? MOSmartCollection,
              let xml = CaptureOneSmartCriteriaParser.xml(from: criteria) else { return }
        do {
            try DataCoreManager.shared.writer().updateSmartAlbumCriteria(
                uuid: collection.uuid, name: trimmedName, criteriaXML: xml
            )
        } catch {
            saveError = error.localizedDescription
            return
        }
        collection.name = trimmedName
        smart.loadAlbumCriteria(xml: xml)
        AppCommandCenter.shared.refreshCollectionsFromDocument()
        session.isDirty = true
        onDismiss()
    }
}

private struct SmartAlbumRuleView: View {
    @Binding var rule: SmartAlbumCriteria.Rule

    var body: some View {
        HStack(spacing: 8) {
            Toggle("Rule enabled", isOn: $rule.enabled).labelsHidden()
            Picker("Field", selection: field) {
                ForEach(SmartAlbumCriteria.Field.allCases, id: \.self) { field in
                    Text(label(for: field)).tag(field)
                }
            }
            .labelsHidden()
            .frame(width: 130)
            Picker("Comparison", selection: $rule.comparison) {
                ForEach(rule.field.operators, id: \.self) { comparison in
                    Text(label(for: comparison)).tag(comparison)
                }
            }
            .labelsHidden()
            .frame(width: 140)
            valueEditor
        }
    }

    private var field: Binding<SmartAlbumCriteria.Field> {
        Binding(get: { rule.field }, set: { selected in
            guard selected != rule.field else { return }
            rule.field = selected
            if let first = selected.operators.first { rule.comparison = first }
            rule.value = selected.defaultValue
        })
    }

    @ViewBuilder private var valueEditor: some View {
        switch rule.field {
        case .rating:
            Picker("Stars", selection: $rule.value) {
                ForEach(0...5, id: \.self) { Text("\($0) ★").tag(String($0)) }
            }
            .labelsHidden()
        case .colorTag:
            Picker("Color tag", selection: $rule.value) {
                ForEach(VariantBase.ColorTag.allCases, id: \.self) { tag in
                    Text(String(describing: tag).capitalized).tag(String(tag.rawValue))
                }
            }
            .labelsHidden()
        case .imageName, .iso:
            TextField(rule.field == .iso ? "ISO" : "Image name", text: $rule.value)
                .textFieldStyle(.roundedBorder)
        }
    }

    private func label(for field: SmartAlbumCriteria.Field) -> String {
        switch field {
        case .rating: return "Rating"
        case .colorTag: return "Color Tag"
        case .imageName: return "Image Name"
        case .iso: return "ISO"
        }
    }

    private func label(for comparison: SmartAlbumCriteria.Comparison) -> String {
        switch comparison {
        case .equal, .textEqual: return "Is"
        case .notEqual, .textNotEqual: return "Is Not"
        case .atLeast: return "At Least"
        case .atMost: return "At Most"
        case .less: return "Less Than"
        case .greater: return "Greater Than"
        case .contains: return "Contains"
        case .notContains: return "Does Not Contain"
        case .begins: return "Starts With"
        case .ends: return "Ends With"
        }
    }
}
