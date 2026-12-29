import AppKit
import SwiftUI

@main
struct Regression {
    static func main() throws {
        setbuf(stdout, nil)
        _ = NSApplication.shared
        try checkWorkflowy()
        try checkDocumentSafety()
        try checkTreeEdits()
        try checkLargeImport()
        if let path = CommandLine.arguments.dropFirst().first {
            let data = try Data(contentsOf: URL(fileURLWithPath: path))
            let root = try OPMLService.parse(data: data, mode: .workflowy)
            print("External OPML items:", try checkRoundTrip(root))
            try render(root: root, name: "import")
        }
        let welcome = try OPMLService.parse(data: Data(contentsOf: URL(fileURLWithPath: "Strata/Resources/Strata-Welcome.opml")))
        precondition(welcome.children.first?.text == "Welcome to Strata")
        try render(root: welcome, name: "welcome")
        try checkEditor()
        try checkTabs()
        print("Strata checks passed")
    }

    static func checkWorkflowy() throws {
        let xml = """
        <?xml version="1.0"?>
        <opml version="2.0"><head><ownerEmail>test@example.com</ownerEmail></head><body>
          <outline text="🙂 &amp;lt;tag&amp;gt; &amp;quot; &amp;#x1F680; &amp; &lt;b&gt;Plan&lt;/b&gt;" _collapsed="true">
            <outline text="&lt;a href=&quot;https://example.org/?a=1&amp;amp;b=2&quot;&gt;A🙂&lt;/a&gt; after" _complete="true"
              _note="One&#10;Two&#9;&lt;a href='https://example.org'&gt;site&lt;/a&gt;&#10;"/>
            <outline text="&lt;time startYear='2026'&gt;Friday&lt;/time&gt; &lt;code&gt;x&lt;/code&gt; &lt;s&gt;old&lt;/s&gt; #tag @work"
              note="&lt;i&gt;Note&lt;/i&gt;&lt;br/&gt;line 2"/>
            <outline text="&lt;span style='font-weight:bold'&gt;X&lt;span style='font-style:italic'&gt;Y&lt;/span&gt;Z&lt;/span&gt;."/>
            <outline text="&lt;mark class='colored c-blue'&gt;A&lt;/mark&gt;&lt;mark class='colored bc-red'&gt;B&lt;/mark&gt;"/>
            <outline text="&lt;mention id='123'&gt; &lt;/mention&gt; &lt;a href='https://workflowy.com/'&gt;#tag&lt;/a&gt;" />
            <outline text=""/>
          </outline>
          <outline text="duplicate"/><outline text="duplicate"/>
        </body></opml>
        """
        let root = try OPMLService.parse(data: Data(xml.utf8), mode: .workflowy)
        let parent = root.children[0]
        precondition(!parent.isExpanded && parent.text == "🙂 <tag> \" 🚀 & Plan")
        precondition(parent.formatting == [.init(kind: .bold, location: parent.text.utf16.count - 4, length: 4)])
        let items = parent.children
        precondition(items[0].isDone && items[0].text == "A🙂 after")
        precondition(items[0].formatting == [.init(kind: .link, location: 0, length: 3, url: "https://example.org/?a=1&b=2")])
        precondition(items[0].note == "One\nTwo\tsite (https://example.org)\n")
        precondition(items[1].text == "Friday x old #tag @work" && items[1].note == "Note\nline 2")
        precondition(items[2].formatting == [.init(kind: .bold, location: 0, length: 3), .init(kind: .italic, location: 1, length: 1)])
        precondition(items[3].formatting == [.init(kind: .highlight, location: 1, length: 1)])
        precondition(items[4].text == "@123 #tag" && items[4].formatting.isEmpty)
        precondition(root.children[1].id != root.children[2].id)
        parent.note = "Tabs\tand\r\nnewlines"
        let count = try checkRoundTrip(root)
        precondition(count == 9)
        let standard = try OPMLService.parse(data: Data(xml.utf8))
        precondition(standard.children[0].text.contains("<b>Plan</b>"))
        let invalid = [TextFormattingSpan(kind: .bold, location: 1, length: .max)]
        precondition(invalid.normalized(forTextLength: 4)[0].length == 3)
    }

    @discardableResult
    static func checkRoundTrip(_ root: OutlineNode) throws -> Int {
        let copy = try OPMLService.parse(data: OPMLService.serialize(root: root))
        var stack = [(root, copy)]
        var count = 0
        while let (a, b) = stack.popLast() {
            precondition(a.text == b.text && a.note == b.note && a.formatting == b.formatting)
            precondition(a.isDone == b.isDone && a.children.count == b.children.count)
            precondition(a.children.isEmpty || a.isExpanded == b.isExpanded)
            for (child, other) in zip(a.children, b.children) {
                precondition(child.parent === a && other.parent === b)
                stack.append((child, other))
                count += 1
            }
        }
        return count
    }

    static func checkDocumentSafety() throws {
        let doc = StrataDocument()
        precondition(doc.store.canReuseForOpening)
        try doc.importWorkflowy(Data("<opml><body><outline text='unsaved'/></body></opml>".utf8))
        precondition(doc.fileURL == nil && doc.isDocumentEdited && !doc.store.canReuseForOpening)
        let copyURL = URL(fileURLWithPath: "build/\(UUID().uuidString).opml")
        defer { try? FileManager.default.removeItem(at: copyURL) }
        try doc.write(to: copyURL, ofType: "org.opml.opml")
        let reopened = StrataDocument()
        try reopened.openContents(at: copyURL)
        precondition(reopened.fileURL == copyURL && reopened.store.root.children.first?.text == "unsaved")
        let original = doc.store.root
        for invalid in ["", "<xml/>", "<opml><body><outline>lost</outline></body></opml>", "<opml/>", "<opml><body/></opml>",
                        "<opml><body><outline text='partial'/>", "<opml><body><body/></body></opml>"] {
            do {
                try doc.importWorkflowy(Data(invalid.utf8))
                fatalError("accepted malformed or empty import")
            } catch {
                precondition(doc.store.root === original && doc.fileURL == nil)
            }
        }
        let text = StrataDocument()
        try text.openContents(at: URL(fileURLWithPath: "README.md"))
        precondition(text.fileURL == nil && text.isDocumentEdited)
    }

    static func checkTreeEdits() throws {
        let child = OutlineNode(text: "Child")
        let branch = OutlineNode(text: "Branch", children: [child])
        let first = OutlineNode(text: "First")
        let last = OutlineNode(text: "Last")
        let store = OutlineStore(root: OutlineNode(children: [first, branch, last]))
        store.selectedNodeIds = [branch.id, child.id]
        store.beginDrag(nodeId: branch.id)
        precondition(!store.canDrop(on: child.id))
        store.updateDropTarget(last.id, above: false)
        precondition(store.performDrop() && store.root.children.last === branch)
        precondition(child.parent === branch)
        store.undo()
        precondition(store.root.children[1].id == branch.id)
        store.redo()
        precondition(store.root.children.last?.id == branch.id)
        store.selectedNodeIds = [branch.id, child.id]
        store.indentSelected()
        precondition(store.root.find(id: child.id)?.parent?.id == branch.id)
        store.unindentSelected()
        precondition(store.root.find(id: child.id)?.parent?.id == branch.id)
        store.searchQuery = "child"
        store.isSearchActive = true
        precondition(store.visibleNodes().map(\.node.id) == [branch.id, child.id])
        try checkRoundTrip(store.root)
    }

    static func checkLargeImport() throws {
        var xml = "<opml><body>"
        for i in 0..<1000 {
            xml += "<outline text='Group \(i)'>"
            for j in 0..<19 {
                xml += "<outline text='Item \(i).\(j) &lt;b&gt;bold&lt;/b&gt;' _note='first&#10;second'/>"
            }
            xml += "</outline>"
        }
        xml += "</body></opml>"
        let start = Date()
        let root = try OPMLService.parse(data: Data(xml.utf8), mode: .workflowy)
        let parsed = Date()
        let count = try checkRoundTrip(root)
        precondition(count == 20000)
        let surface = AppKitOutlineDocumentView()
        let store = OutlineStore(root: root)
        surface.store = store
        let layout = Date()
        let rect = CGRect(x: 0, y: 0, width: 720, height: 640)
        surface.reloadData(availableWidth: 720, visibleRect: rect)
        let cached = Date()
        surface.reloadData(availableWidth: 720, visibleRect: rect)
        print(String(format: "20,000 items — parse %.3fs, round trip %.3fs, layout %.3fs, repeat %.3fs",
                     parsed.timeIntervalSince(start), layout.timeIntervalSince(parsed),
                     cached.timeIntervalSince(layout), -cached.timeIntervalSinceNow))
    }

    static func render(root: OutlineNode, name: String) throws {
        let store = OutlineStore(root: root)
        let view = AppKitOutlineScrollView(frame: NSRect(x: 0, y: 0, width: 720, height: 640))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        for (style, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            window.appearance = NSAppearance(named: appearance)
            view.updateStore(store)
            view.layoutSubtreeIfNeeded()
            let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: image)
            try image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "build/\(name)-\(style).png"))
        }
    }

    static func checkEditor() throws {
        let node = OutlineNode(text: "AlphaBeta")
        let store = OutlineStore(root: OutlineNode(children: [node]))
        let view = AppKitOutlineScrollView(frame: NSRect(x: 0, y: 0, width: 720, height: 640))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        store.requestFocus(node.id, cursorPosition: 5)
        view.updateStore(store)
        let editor = view.documentView!.subviews.compactMap { $0 as? AppKitOutlineEditorTextView }.first!
        precondition(editor.selectedRange.location == 5)
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        precondition(store.root.children.map(\.text) == ["Alpha", "Beta"], "Split duplicated text")
        store.undo()
        view.updateStore(store)
        precondition(store.root.children.map(\.text) == ["AlphaBeta"] && store.canRedo)
        store.redo()
        view.updateStore(store)
        precondition(store.root.children.map(\.text) == ["Alpha", "Beta"])
        editor.setSelectedRange(NSRange(location: 0, length: 4))
        editor.wrapUnderline()
        editor.wrapHighlight()
        let edited = store.root.children[1]
        precondition(Set(edited.formatting.map(\.kind)) == [.underline, .highlight])
        editor.setSelectedRange(NSRange(location: 4, length: 0))
        for char in " **bold** *slant* ==light==" {
            editor.insertText(String(char), replacementRange: editor.selectedRange)
        }
        precondition(edited.text == "Beta bold slant light")
        precondition(Set(edited.formatting.map(\.kind)).isSuperset(of: [.bold, .italic, .highlight]))
        try checkRoundTrip(store.root)

        let surface = view.documentView as! AppKitOutlineDocumentView
        func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) -> NSEvent {
            let location = surface.convert(NSPoint(x: x, y: y), to: nil)
            return NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                                      timestamp: 0, windowNumber: window.windowNumber,
                                      context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        surface.mouseDown(with: mouse(.leftMouseDown, 75, 29))
        surface.mouseDragged(with: mouse(.leftMouseDragged, 75, 72))
        surface.mouseUp(with: mouse(.leftMouseUp, 75, 72))
        precondition(store.root.children.first === edited)
        store.undo()
        view.updateStore(store)
        precondition(store.root.children.first?.text == "Alpha")
    }

    static func checkTabs() throws {
        NSWindow.allowsAutomaticWindowTabbing = false
        let docs = [StrataDocument(), StrataDocument()]
        let windows = docs.map { doc -> NSWindow in
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 640),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.alphaValue = 0
            doc.addWindowController(StrataWindowController(window: window))
            WindowTabCoordinator.configure(window)
            window.orderFront(nil)
            SessionState.associate(store: doc.store, with: window)
            return window
        }
        defer {
            for window in windows {
                SessionState.forget(window: window)
                window.close()
            }
            SessionState.saveOpenDocuments()
        }
        windows[0].addTabbedWindow(windows[1], ordered: .above)
        for (index, doc) in docs.enumerated() {
            try doc.importWorkflowy(Data("<opml><body><outline text='Tab \(index)'/></body></opml>".utf8))
        }
        precondition(SessionState.saveOpenDocuments())
        let groups = SessionState.loadSavedWindowGroups()
        precondition(groups.count == 1 && groups[0].count == 2)
        for (index, entry) in groups[0].enumerated() {
            let root = try OPMLService.parse(data: Data(contentsOf: entry.url))
            precondition(entry.isDraft && root.children.first?.text == "Tab \(index)")
        }
        SessionState.forget(window: windows[1])
        windows[1].close()
        WindowTabCoordinator.configure(windows[0])
        precondition((windows[0].tabGroup?.windows.count ?? 1) == 1)
    }
}
