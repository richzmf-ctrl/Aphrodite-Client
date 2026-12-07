import SwiftUI

struct JarvisHomeView: View {
    @EnvironmentObject var jarvis: JarvisEngine
    @State private var note = ""

    var body: some View {
        List {
            Section {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: jarvis.availability.ready ? "cpu.fill" : "exclamationmark.triangle.fill")
                        .font(.title2).foregroundStyle(jarvis.availability.ready ? Theme.success : Theme.warning)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(jarvis.availability.ready ? "Local model ready" : "Local model not available").font(.headline)
                        Text(jarvis.availability.detail).font(.caption).foregroundStyle(.secondary)
                        Text("No remote language model is ever called.").font(.caption2).foregroundStyle(Theme.roseGold)
                    }
                }
                Button("Re-check model") { jarvis.refreshAvailability() }
            }
            .listRowBackground(Color.black.opacity(0.3))
            Section("Departments") {
                ForEach(JarvisDepartment.allCases) { d in
                    NavigationLink {
                        JarvisChatView(department: d).aphScreen(d.title)
                    } label: {
                        Label(d.title, systemImage: d.symbol)
                    }
                }
            }
            .listRowBackground(Color.black.opacity(0.3))
            Section("Project memory") {
                ForEach(jarvis.memory, id: \.self) { Text($0).font(.callout) }
                    .onDelete { jarvis.forget(at: $0) }
                HStack {
                    TextField("Remember something…", text: $note)
                    Button("Save") { jarvis.remember(note); note = "" }.disabled(note.isEmpty)
                }
            }
            .listRowBackground(Color.black.opacity(0.3))
        }
        .aphScreen("J.A.R.V.I.S.")
    }
}

struct JarvisChatView: View {
    @EnvironmentObject var jarvis: JarvisEngine
    let department: JarvisDepartment
    var pageContext: (() async -> String?)? = nil
    @State private var input = ""
    @State private var includePage = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if jarvis.messages(department).isEmpty {
                            Text("Ask the \(department.title) department anything. Conversations stay on this iPhone.")
                                .font(.callout).foregroundStyle(.secondary).padding()
                        }
                        ForEach(jarvis.messages(department)) { m in bubble(m).id(m.id) }
                        if jarvis.busy { ProgressView().tint(Theme.roseGold).padding() }
                    }
                    .padding()
                }
                .onChange(of: jarvis.messages(department).count) { _ in
                    if let last = jarvis.messages(department).last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
            }
            VStack(spacing: 6) {
                if pageContext != nil {
                    Toggle("Include current page text", isOn: $includePage).font(.caption).tint(Theme.roseGold)
                }
                HStack {
                    TextField("Message J.A.R.V.I.S.", text: $input, axis: .vertical)
                        .lineLimit(1...4)
                        .padding(10).background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                    Button(action: send) { Image(systemName: "arrow.up.circle.fill").font(.title) }
                        .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty || jarvis.busy)
                        .foregroundStyle(Theme.roseGold)
                }
            }
            .padding(10)
            .background(Theme.burgundyDeep.opacity(0.9))
        }
        .toolbar {
            Button { jarvis.clear(department) } label: { Image(systemName: "trash") }
        }
    }

    private func send() {
        let text = input
        input = ""
        Task {
            var ctx: String?
            if includePage, let pageContext { ctx = await pageContext() }
            await jarvis.send(text, department: department, context: ctx)
        }
    }

    @ViewBuilder private func bubble(_ m: JarvisMessage) -> some View {
        let isUser = m.role == .user
        VStack(alignment: isUser ? .trailing : .leading, spacing: 3) {
            Text(m.text)
                .textSelection(.enabled)
                .padding(12)
                .background(isUser ? AnyShapeStyle(Theme.roseGradient) : AnyShapeStyle(Color.white.opacity(0.08)),
                            in: RoundedRectangle(cornerRadius: 16))
                .foregroundStyle(isUser ? Theme.ink : .white)
            if let e = m.engine { Text(e).font(.caption2).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
    }
}
