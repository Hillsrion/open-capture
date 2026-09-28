import SwiftUI
import AppCoreShared
import DataCore

public struct SmartAlbumEditorView: View {
    private enum CriterionKind: String, CaseIterable {
        case all = "All Images"
        case rating = "Rating Is"
        case colorTag = "Color Tag Is"
    }

    @ObservedObject var collection: CollectionBase
    var session: SessionBase
    var onDismiss: () -> Void
    
    @State private var name: String
    @State private var criterionKind: CriterionKind
    @State private var rating: Int
    @State private var colorTag: Int
    @State private var saveError: String?
    private let hasUnsupportedCriteria: Bool
    
    public init(collection: CollectionBase, session: SessionBase, onDismiss: @escaping () -> Void) {
        self.collection = collection
        self.session = session
        self.onDismiss = onDismiss
        self._name = State(initialValue: collection.name ?? "New Smart Album")
        let predicate = (collection as? SmartAlbum)?.predicate
        self.hasUnsupportedCriteria = predicate.flatMap(CaptureOneSmartCriteriaParser.xml(from:)) == nil
        let initialKind: CriterionKind
        if let exactRating = predicate?.minRating, predicate?.maxRating == exactRating,
           predicate?.colorTags == nil, predicate?.searchText == nil {
            initialKind = .rating
        } else if predicate?.colorTags?.count == 1, predicate?.minRating == nil,
                  predicate?.maxRating == nil, predicate?.searchText == nil {
            initialKind = .colorTag
        } else {
            initialKind = .all
        }
        self._criterionKind = State(initialValue: initialKind)
        self._rating = State(initialValue: predicate?.minRating ?? 5)
        self._colorTag = State(initialValue: predicate?.colorTags?.first ?? 1)
        self._saveError = State(initialValue: nil)
    }
    
    public var body: some View {
        VStack(spacing: 16) {
            Text("Edit Smart Album")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
            
            HStack {
                Text("Name:")
                    .frame(width: 80, alignment: .trailing)
                TextField("Smart Album Name", text: $name)
                    .textFieldStyle(.roundedBorder)
            }
            
            Divider()
            
            VStack(alignment: .leading, spacing: 10) {
                if hasUnsupportedCriteria {
                    // TODO(original parity): decode nested MatchOperator groups and the remaining
                    // condition keys before allowing edits that could discard saved criteria.
                    Text("This Smart Album uses criteria that cannot be edited safely yet.")
                        .foregroundStyle(.secondary)
                } else {
                    Picker("Condition", selection: $criterionKind) {
                        ForEach(CriterionKind.allCases, id: \.self) { kind in
                            Text(kind.rawValue).tag(kind)
                        }
                    }
                    if criterionKind == .rating {
                        Picker("Stars", selection: $rating) {
                            ForEach(0...5, id: \.self) { value in Text("\(value)").tag(value) }
                        }
                    } else if criterionKind == .colorTag {
                        Picker("Tag", selection: $colorTag) {
                            ForEach(0...7, id: \.self) { value in Text("\(value)").tag(value) }
                        }
                    }
                }
            }
            .padding()
            .background(Color.white.opacity(0.05))
            .cornerRadius(8)

            if let saveError {
                Text(saveError).foregroundStyle(.red).font(.caption)
            }
            
            HStack {
                Spacer()
                Button("Cancel") {
                    onDismiss()
                }
                Button("Save") {
                    saveChanges()
                }
                .disabled(hasUnsupportedCriteria || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding()
        .frame(width: 400)
    }
    
    private func saveChanges() {
        let predicate: COFilterPredicate
        switch criterionKind {
        case .all: predicate = COFilterPredicate()
        case .rating: predicate = COFilterPredicate(minRating: rating, maxRating: rating)
        case .colorTag: predicate = COFilterPredicate(colorTags: [colorTag])
        }
        guard let xml = CaptureOneSmartCriteriaParser.xml(from: predicate) else { return }
        do {
            try DataCoreManager.shared.writer().updateSmartAlbumCriteria(
                uuid: collection.uuid, name: name, criteriaXML: xml
            )
        } catch {
            saveError = error.localizedDescription
            return
        }
        collection.name = name
        collection.smartCriteriaXML = xml
        (collection as? SmartAlbum)?.predicate = predicate
        if let databaseURL = DataCoreManager.shared.documentURL,
           let images = try? DatabaseImageLoader.loadImages(
               reader: DataCoreManager.shared.reader(), databaseURL: databaseURL,
               context: session.managedObjectContext
           ) {
            collection.itemCount = images.filter {
                !$0.isTrashed && CollectionGraphLoader.matches($0, predicate: predicate)
            }.count
        }
        session.isDirty = true
        onDismiss()
    }
}
