// Lemonyde: original code, MIT licensed (see LICENSE).
import SwiftUI

@main
struct LemonydeApp: App {
    @StateObject private var model = EditorModel()
    var body: some Scene { WindowGroup { EditorView(model: model) } }
}
