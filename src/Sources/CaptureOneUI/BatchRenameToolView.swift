import AppKit
import SwiftUI
import AppCoreShared

/// Reconstructed high-fidelity Batch Rename tool (UI-204).
/// Aligned with Capture One 16.7 visual standards.
public struct BatchRenameToolView: View {
    @State private var method: Int = 0 // 0: Text and Tokens, 1: Find and Replace
    @State private var formatText: String = "[Image Name]_[Sequence ID]"
    @State private var findText: String = ""
    @State private var replaceText: String = ""
    @State private var sequenceID: Int = 1
    @State private var sequenceIncrement: Int = 1
    @State private var showSequenceSettings: Bool = false
    @State private var tokenField = TokenFormatFieldProxy()
    
    @ObservedObject private var commands = AppCommandCenter.shared
    
    public init() {}
    
    public var body: some View {
        COToolSection("Batch Rename", toolID: "BatchRename") {
            VStack(alignment: .leading, spacing: 10) {
                // Method Picker
                VStack(alignment: .leading, spacing: 4) {
                    Text("Method").font(.system(size: 11)).foregroundColor(CaptureOneTheme.Colors.textSecondary)
                    Picker("", selection: $method) {
                        Text("Text and Tokens").tag(0)
                        Text("Find and Replace").tag(1)
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                }
                
                if method == 0 {
                    // Text and Tokens
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Format").font(.system(size: 11)).foregroundColor(CaptureOneTheme.Colors.textSecondary)
                            Spacer()
                            // Sequence Settings Gear (Fidelity FIX)
                            Button(action: { showSequenceSettings.toggle() }) {
                                Image(systemName: "gearshape.fill")
                                    .font(.system(size: 10))
                                    .foregroundColor(showSequenceSettings ? CaptureOneTheme.Colors.activeHighlight : .gray)
                            }
                            .buttonStyle(.plain)
                            .popover(isPresented: $showSequenceSettings) {
                                sequenceSettingsPopover
                            }
                        }
                        
                        HStack(spacing: 0) {
                            TokenFormatFieldEditor(text: $formatText, proxy: tokenField)
                                .padding(4)
                                .background(Color.black.opacity(0.2))
                                .overlay(Rectangle().stroke(Color.white.opacity(0.1), lineWidth: 0.5))
                            
                            Menu {
                                ForEach(["Image Name", "Sequence ID", "Counter", "Date", "Camera", "Job Name"], id: \.self) { token in
                                    Button(token) { insertPickedToken(token) }
                                }
                            } label: {
                                Text("...")
                                    .font(.system(size: 12, weight: .bold))
                                    .frame(width: 24, height: 21)
                                    .background(Color.white.opacity(0.1))
                                    .overlay(Rectangle().stroke(Color.white.opacity(0.1), lineWidth: 0.5))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } else {
                    // Find and Replace
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Find").font(.system(size: 11)).foregroundColor(CaptureOneTheme.Colors.textSecondary).frame(width: 50, alignment: .leading)
                            TextField("", text: $findText)
                                .textFieldStyle(RoundedBorderTextFieldStyle())
                                .font(.system(size: 11))
                        }
                        HStack {
                            Text("Replace").font(.system(size: 11)).foregroundColor(CaptureOneTheme.Colors.textSecondary).frame(width: 50, alignment: .leading)
                            TextField("", text: $replaceText)
                                .textFieldStyle(RoundedBorderTextFieldStyle())
                                .font(.system(size: 11))
                        }
                    }
                }
                
                Divider().background(Color.white.opacity(0.05))
                
                // Sample Preview
                VStack(alignment: .leading, spacing: 2) {
                    Text("Example:").font(.system(size: 10)).foregroundColor(.gray)
                    Text(generateSampleName())
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.white)
                }
                
                Button(action: {
                    let variants = commands.selectedVariantsForExport
                    do {
                        if method == 0 {
                            let tokens = CaptureNamingFormatter.parse(formatString: formatText)
                            let names = variants.enumerated().map { index, variant in
                                COTokenNamingManager.shared.resolve(
                                    tokens: tokens, variant: variant,
                                    counter: sequenceID + index * sequenceIncrement
                                )
                            }
                            try commands.batchRenameController.execute(on: variants, names: names)
                        } else {
                            try commands.batchRenameController.executeFindReplace(
                                on: variants, find: findText, replace: replaceText
                            )
                        }
                    } catch {
                        commands.notice = AppNotice(title: "Batch Rename Failed", message: error.localizedDescription)
                    }
                }) {
                    Text("Rename")
                        .font(.system(size: 11, weight: .bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                        .background(CaptureOneTheme.Colors.activeHighlight)
                        .foregroundColor(.black)
                        .cornerRadius(4)
                }
                .buttonStyle(.plain)
                .disabled(commands.selectedVariantsForExport.isEmpty)
                .padding(.top, 4)
            }
            .padding(.vertical, 4)
        }
    }
    
    private var sequenceSettingsPopover: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Sequence Settings").font(.headline)
            Stepper("Start at: \(sequenceID)", value: $sequenceID, in: 0...99999)
            Stepper("Increment: \(sequenceIncrement)", value: $sequenceIncrement, in: 1...100)
            Button("Reset Counter") { sequenceID = 1 }
                .buttonStyle(.bordered)
        }
        .padding()
        .frame(width: 200)
    }
    
    /// Measured at TokenFieldController.tokenPicked: (Main 0x101395c14): a picked token
    /// replaces the token-completion range at the cursor - an unterminated "[" before
    /// the insertion point - and never appends at the end. With no partial token being
    /// typed, the range is the empty range at the insertion point, and the insertion
    /// point ends after the inserted token. A non-empty selection takes the range the
    /// field editor's insertText: would replace. With no live editor mounted yet, the
    /// token falls back to the tail.
    private func insertPickedToken(_ token: String) {
        let rendered = "[\(token)]"
        guard let textView = tokenField.textView else {
            formatText += rendered
            return
        }
        let range = TokenFormatFieldProxy.completionRange(
            content: textView.string as NSString, selected: textView.selectedRange()
        )
        textView.textStorage?.replaceCharacters(in: range, with: rendered)
        let inserted = (rendered as NSString).length
        textView.setSelectedRange(NSRange(location: range.location + inserted, length: 0))
        formatText = textView.string
    }

    private func generateSampleName() -> String {
        if let variant = commands.selectedVariantsForExport.first, let image = variant.image {
            if method == 0 {
                let name = COTokenNamingManager.shared.resolve(
                    format: formatText, variant: variant, counter: sequenceID
                )
                return name + "." + URL(fileURLWithPath: image.path).pathExtension
            }
            return image.displayName.replacingOccurrences(of: findText, with: replaceText)
                + "." + URL(fileURLWithPath: image.path).pathExtension
        }
        if method == 0 {
            var sample = formatText
            sample = sample.replacingOccurrences(of: "[Image Name]", with: "DSC0042")
            let sequenceStr = String(format: "%04d", sequenceID)
            sample = sample.replacingOccurrences(of: "[Sequence ID]", with: sequenceStr)
            return sample + ".ARW"
        } else {
            if findText.isEmpty { return "DSC0042.ARW" }
            return "DSC0042".replacingOccurrences(of: findText, with: replaceText) + ".ARW"
        }
    }
}

/// The token format field: an NSTextView-backed editor so picked tokens obey the
/// measured insertion law at the cursor. The native's field is TokenFieldEditor
/// (Main 0x101c42018), an NSTextView whose field editor receives the token string.
private struct TokenFormatFieldEditor: NSViewRepresentable {
    @Binding var text: String
    var proxy: TokenFormatFieldProxy

    final class Coordinator: NSObject, NSTextViewDelegate {
        let text: Binding<String>
        init(text: Binding<String>) {
            self.text = text
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            text.wrappedValue = textView.string
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> NSTextView {
        let textView = NSTextView()
        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        textView.textColor = NSColor.white
        textView.insertionPointColor = NSColor.white
        textView.delegate = context.coordinator
        textView.string = text
        textView.isVerticallyResizable = false
        textView.isHorizontallyResizable = false
        textView.textContainer?.heightTracksTextView = true
        textView.autoresizingMask = [.width]
        proxy.textView = textView
        return textView
    }

    func updateNSView(_ textView: NSTextView, context: Context) {
        if textView.string != text {
            textView.string = text
        }
        proxy.textView = textView
    }

    static func dismantleNSView(_ textView: NSTextView, coordinator: Coordinator) {
        textView.delegate = nil
    }
}

/// Holds the live format-field editor so the token menu can apply the
/// measured insertion law without going through the SwiftUI text binding.
final class TokenFormatFieldProxy {
    weak var textView: NSTextView?

    /// The completion range a picked token replaces, from the measured
    /// TokenFieldController.tokenPicked: law (Main 0x101395c14): the field editor's
    /// storage gets replaceCharactersInRange:withAttributedString: with the token
    /// attachment, over the range the completion flow had open. A non-empty
    /// selection is what the field editor's insertText: would replace; an
    /// unterminated "[" before the insertion point is the partial token being
    /// completed; anything else inserts at the empty range at the cursor.
    static func completionRange(content: NSString, selected: NSRange) -> NSRange {
        if selected.length > 0 { return selected }
        let cursor = selected.location
        let openBracket: unichar = 0x5B  // "["
        let closeBracket: unichar = 0x5D  // "]"
        var index = cursor
        while index > 0 {
            index -= 1
            let character = content.character(at: index)
            if character == openBracket {
                return NSRange(location: index, length: cursor - index)
            }
            if character == closeBracket {
                break
            }
        }
        return NSRange(location: cursor, length: 0)
    }
}
