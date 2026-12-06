import SwiftUI
import Combine
import MarkVaultCore

/// Interactive knowledge graph: notes as dots, links as lines. Drag a note to move it, drag the background
/// to pan, pinch or use the slider to zoom, click a note to open it.
struct GraphView: View {
    @Bindable var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var local = true
    @State private var depth = 2
    @State private var filter = ""
    @State private var nodes: [VaultFile] = []
    @State private var edges: [(Int, Int)] = []
    @State private var layout = ForceLayout(nodeCount: 0, edges: [])
    @State private var zoom: Double = 1
    @State private var pan = CGSize.zero
    @State private var panStart = CGSize.zero
    @State private var dragging: Int?
    @State private var hovered: Int?
    @GestureState private var pinch: Double = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let ticker = Timer.publish(every: 1.0 / 60, on: .main, in: .common).autoconnect()

    private var center: URL? { local ? store.session?.id : nil }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("Graph").font(.title3.bold())
                Picker("Scope", selection: $local) {
                    Text("This note").tag(true)
                    Text("Whole vault").tag(false)
                }.pickerStyle(.segmented).labelsHidden().fixedSize().disabled(store.session == nil)
                if local {
                    Stepper("Depth \(depth)", value: $depth, in: 1...4).fixedSize()
                }
                TextField("Highlight notes", text: $filter).textFieldStyle(.roundedBorder).frame(width: 180)
                Spacer()
                Slider(value: $zoom, in: 0.2...3) { Text("Zoom") }.frame(width: 140)
                Text("\(nodes.count) notes · \(edges.count) links").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(14)
            Divider()
            GeometryReader { proxy in
                Canvas { context, size in draw(in: &context, size: size) }
                .onReceive(ticker) { _ in
                    // Step the simulation only while it is still moving.
                    if !layout.isSettled { layout.step() }
                }
                .contentShape(Rectangle())
                .gesture(dragGesture(size: proxy.size))
                .simultaneousGesture(MagnifyGesture().updating($pinch) { value, state, _ in state = value.magnification }
                    .onEnded { zoom = min(3, max(0.2, zoom * $0.magnification)) })
                .onContinuousHover { phase in
                    if case .active(let point) = phase { hovered = node(at: point, size: proxy.size) } else { hovered = nil }
                }
                .onTapGesture { point in
                    if let index = node(at: point, size: proxy.size) {
                        let url = nodes[index].url
                        Task { await store.open(url) }
                        dismiss()
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("Graph of \(nodes.count) notes and \(edges.count) links"))
            }
            .background(Color(nsColor: .textBackgroundColor))
        }
        .frame(minWidth: 760, minHeight: 560)
        .onAppear(perform: rebuild)
        .onChange(of: local) { _, _ in rebuild() }
        .onChange(of: depth) { _, _ in rebuild() }
    }

    private func rebuild() {
        let graph = store.graph(center: center, depth: depth)
        nodes = graph.nodes
        edges = graph.edges
        layout = ForceLayout(nodeCount: nodes.count, edges: edges)
        // Reduce Motion: show the settled graph without animating. Big graphs settle most of the way first.
        if reduceMotion { layout.run(steps: 400) } else if nodes.count > 300 { layout.run(steps: 150) }
        pan = .zero
        panStart = .zero
    }

    private var scale: Double { zoom * pinch }

    private func screen(_ point: ForceLayout.Point, size: CGSize) -> CGPoint {
        CGPoint(x: size.width / 2 + pan.width + point.x * scale, y: size.height / 2 + pan.height + point.y * scale)
    }

    private func node(at point: CGPoint, size: CGSize) -> Int? {
        var best: (Int, Double)?
        for (index, position) in layout.positions.enumerated() {
            let p = screen(position, size: size)
            let distance = hypot(p.x - point.x, p.y - point.y)
            if distance < max(10, radius(index) * scale + 4), distance < (best?.1 ?? .infinity) { best = (index, distance) }
        }
        return best?.0
    }

    private func degree(_ index: Int) -> Int { edges.reduce(0) { $0 + ($1.0 == index || $1.1 == index ? 1 : 0) } }
    private func radius(_ index: Int) -> Double { 4 + min(10, Double(degree(index)).squareRoot() * 2) }

    private func matches(_ index: Int) -> Bool {
        filter.isEmpty || SearchNormalizer.normalize(nodes[index].title).contains(SearchNormalizer.normalize(filter))
    }

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let focus = hovered ?? dragging
        let neighbours = Set(edges.compactMap { edge -> Int? in
            guard let focus else { return nil }
            return edge.0 == focus ? edge.1 : edge.1 == focus ? edge.0 : nil
        })
        for (a, b) in edges {
            var path = Path()
            path.move(to: screen(layout.positions[a], size: size))
            path.addLine(to: screen(layout.positions[b], size: size))
            let active = focus != nil && (a == focus || b == focus)
            context.stroke(path, with: .color(active ? .accentColor : .secondary.opacity(focus == nil ? 0.35 : 0.12)),
                           lineWidth: active ? 1.6 : 0.8)
        }
        for index in nodes.indices {
            let p = screen(layout.positions[index], size: size)
            let r = radius(index) * max(0.6, scale)
            let isCurrent = nodes[index].url == store.session?.id
            let dimmed = (focus != nil && index != focus && !neighbours.contains(index)) || !matches(index)
            let color: Color = isCurrent ? .orange : (!filter.isEmpty && matches(index)) ? .accentColor : VaultStyle.accent
            context.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)),
                         with: .color(color.opacity(dimmed ? 0.2 : 0.9)))
            // Labels when zoomed in, for the focused neighbourhood, or for matches.
            if scale > 0.8 || index == focus || neighbours.contains(index) || isCurrent || (!filter.isEmpty && matches(index)) {
                let label = Text(nodes[index].title).font(.system(size: UIScale.shared.scaled(10.5)))
                    .foregroundStyle(dimmed ? .tertiary : .primary)
                context.draw(label, at: CGPoint(x: p.x, y: p.y + r + 8), anchor: .center)
            }
        }
    }

    private func dragGesture(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { value in
                if dragging == nil, value.translation == .zero || hypot(value.translation.width, value.translation.height) < 4 {
                    dragging = node(at: value.startLocation, size: size)
                }
                if let dragging {
                    let x = (value.location.x - size.width / 2 - pan.width) / scale
                    let y = (value.location.y - size.height / 2 - pan.height) / scale
                    layout.move(dragging, to: ForceLayout.Point(x: x, y: y))
                } else {
                    pan = CGSize(width: panStart.width + value.translation.width, height: panStart.height + value.translation.height)
                }
            }
            .onEnded { _ in
                dragging = nil
                panStart = pan
            }
    }
}
