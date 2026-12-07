import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

extension UTType {
    static let aphMorph = UTType(exportedAs: "com.aphrodite.morph", conformingTo: .json)
}

struct MorphLibraryView: View {
    @EnvironmentObject var library: MorphLibrary
    @State private var showImporter = false
    @State private var shareURL: URL?
    @State private var message: String?
    @State private var newName = ""
    @State private var showNew = false
    @State private var confirmDelete: MorphProfile?

    var body: some View {
        List {
            Section {
                ForEach(library.profiles) { p in
                    NavigationLink { MorphEditorView(profileID: p.id) } label: { MorphRow(profile: p, active: p.id == library.selectedAppearanceID) }
                        .swipeActions(edge: .trailing) {
                            if !p.isOriginal { Button("Delete", role: .destructive) { confirmDelete = p } }
                            Button("Duplicate") { library.duplicate(p) }.tint(Theme.roseGoldDeep)
                        }
                        .swipeActions(edge: .leading) {
                            Button("Use") { library.selectedAppearanceID = p.id; library.persist() }.tint(Theme.success)
                            Button("Export") { export([p]) }.tint(.blue)
                        }
                }
            } header: {
                Text("\(library.profiles.count) morphs • unlimited slots (storage-bound)")
            }
            .listRowBackground(Color.black.opacity(0.3))
            Section("Exchange & backup") {
                Button { showNew = true } label: { Label("Create morph", systemImage: "plus.circle") }
                Button { showImporter = true } label: { Label("Import (.aphmorph / Windows JSON)", systemImage: "square.and.arrow.down") }
                Button { export(library.profiles) } label: { Label("Back up all morphs", systemImage: "externaldrive") }
                if let shareURL {
                    ShareLink(item: shareURL) { Label("Share \(shareURL.lastPathComponent)", systemImage: "square.and.arrow.up") }
                    Text("Also saved in Files › On My iPhone › Aphrodite › Exports").font(.caption2).foregroundStyle(.secondary)
                }
                if let message { Text(message).font(.caption).foregroundStyle(Theme.roseGold) }
            }
            .listRowBackground(Color.black.opacity(0.3))
        }
        .aphScreen("Morph Library")
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.aphMorph, .json, .data], allowsMultipleSelection: true) { r in
            switch r {
            case .success(let urls):
                var total = 0
                for u in urls {
                    do { total += try library.importPackage(at: u) } catch { message = error.localizedDescription }
                }
                if total > 0 { message = "Imported \(total) morph\(total == 1 ? "" : "s")" }
            case .failure(let e): message = e.localizedDescription
            }
        }
        .alert("New morph", isPresented: $showNew) {
            TextField("Character name", text: $newName)
            Button("Create") { if !newName.isEmpty { library.create(name: newName); newName = "" } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Create an original fictional character, yourself, or someone who has given you permission.") }
        .alert("Delete \(confirmDelete?.name ?? "")?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } })) {
            Button("Delete permanently", role: .destructive) { if let p = confirmDelete { library.delete(p) }; confirmDelete = nil }
            Button("Cancel", role: .cancel) { confirmDelete = nil }
        } message: { Text("Its reference photos and assets are erased from this iPhone.") }
    }

    private func export(_ list: [MorphProfile]) {
        do { shareURL = try library.exportPackage(list); message = "Exported \(list.count) morph(s)" }
        catch { message = error.localizedDescription }
    }
}

private struct MorphRow: View {
    @EnvironmentObject var library: MorphLibrary
    let profile: MorphProfile
    let active: Bool
    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let img = library.faceTexture(for: profile) {
                    Image(uiImage: img).resizable().scaledToFill()
                } else {
                    ZStack {
                        Theme.roseGradient
                        Text(String(profile.name.prefix(1))).font(Theme.title(22)).foregroundStyle(Theme.burgundyDeep)
                    }
                }
            }
            .frame(width: 52, height: 52).clipShape(Circle())
            .overlay(Circle().strokeBorder(active ? Theme.roseGold : .clear, lineWidth: 2))
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(profile.name).font(.headline)
                    if profile.isBuiltIn { StatusPill(text: "BUILT-IN") }
                    if active { StatusPill(text: "ACTIVE", kind: .ok) }
                }
                Text("\(profile.morphID) • \(profile.body.presentation.title) • hair \(profile.hair.length.title.lowercased())").font(.caption2).foregroundStyle(.secondary)
                Text("Modified \(profile.modifiedAt.formatted(date: .abbreviated, time: .shortened))").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

struct MorphEditorView: View {
    @EnvironmentObject var library: MorphLibrary
    @EnvironmentObject var media: MediaLibrary
    let profileID: UUID
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var linkPlatform = "Instagram"
    @State private var linkHandle = ""

    var body: some View {
        if let p = library.profile(profileID) {
            let bind = ProfileBinder(library: library, id: profileID)
            Form {
                Section("Identity") {
                    TextField("Character name", text: bind(\.name, "Renamed"))
                    LabeledContent("Morph ID", value: p.morphID)
                    LabeledContent("Created", value: p.createdAt.formatted(date: .abbreviated, time: .shortened))
                    Picker("Default clone mode", selection: bind(\.rendering.defaultCloneMode)) { ForEach(CloneMode.allCases) { Text($0.title).tag($0) } }
                    Button("Use this morph in the Mirror") { library.selectedAppearanceID = p.id; library.cloneMode = p.rendering.defaultCloneMode; library.persist() }
                }
                Section {
                    Picker("Appearance source", selection: bind(\.authorization.kind, "Authorization")) {
                        ForEach(AuthorizationKind.allCases) { Text($0.title).tag($0) }
                    }
                    TextField("Permission / licence note", text: bind(\.authorization.note), axis: .vertical)
                    if p.authorization.confirmedAt == nil {
                        Button("I confirm I have the right to use this appearance") {
                            var q = p; q.authorization.confirmedAt = Date(); library.update(q, change: "Authorization confirmed")
                        }
                    } else {
                        Label("Confirmed \(p.authorization.confirmedAt!.formatted(date: .abbreviated, time: .omitted))", systemImage: "checkmark.seal").foregroundStyle(Theme.success)
                    }
                } header: { Text("Authorization") } footer: {
                    Text("Aphrodite is for original characters, yourself, or people/characters you are authorised to portray. Do not use it to impersonate anyone or deceive people.")
                }
                Section {
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(p.referenceImages, id: \.self) { name in
                                if let img = library.referenceImage(name, of: p) {
                                    Image(uiImage: img).resizable().scaledToFill().frame(width: 90, height: 110).clipShape(RoundedRectangle(cornerRadius: 10))
                                        .contextMenu { Button("Remove", role: .destructive) { library.removeReferenceImage(name, from: p) } }
                                }
                            }
                        }
                    }
                    PhotosPicker(selection: $pickerItems, maxSelectionCount: 5, matching: .images) {
                        Label("Add reference photos", systemImage: "photo.badge.plus")
                    }
                    Toggle("Use first reference as face texture", isOn: bind(\.face.useReferenceTexture))
                    LabeledSlider(title: "Texture scale", value: bind(\.face.textureScale), range: 0.6...1.6)
                    LabeledSlider(title: "Texture offset X", value: bind(\.face.textureOffsetX), range: -1...1)
                    LabeledSlider(title: "Texture offset Y", value: bind(\.face.textureOffsetY), range: -1...1)
                    LabeledSlider(title: "Face replacement opacity", value: bind(\.face.faceOpacity), range: 0.3...1)
                } header: { Text("Reference images") } footer: {
                    Text("A frontal, evenly lit photo works best. Faces are located on-device with Vision; photos are stored encrypted in the app.")
                }
                Section("Studios") {
                    NavigationLink("Hair Studio") { HairStudioView() }
                    NavigationLink("Body & Face Studio") { BodyStudioView() }
                    NavigationLink("Wardrobe (\(p.wardrobe.items.count))") { WardrobeView() }
                    NavigationLink("Voice Studio") { VoiceStudioView() }
                }
                Section("Disclosed creator accounts") {
                    ForEach(p.creatorLinks) { l in
                        VStack(alignment: .leading) {
                            Text("\(l.platform): \(l.handle)")
                            Text(l.disclosedAsVirtual ? "Disclosed as virtual creator" : "Not marked as disclosed").font(.caption2)
                                .foregroundStyle(l.disclosedAsVirtual ? Theme.success : Theme.warning)
                        }
                    }
                    .onDelete { idx in var q = p; q.creatorLinks.remove(atOffsets: idx); library.update(q, change: "Removed link") }
                    HStack {
                        TextField("Platform", text: $linkPlatform).frame(width: 100)
                        TextField("@handle", text: $linkHandle).textInputAutocapitalization(.never)
                        Button("Add") {
                            var q = p
                            q.creatorLinks.append(CreatorLink(platform: linkPlatform, handle: linkHandle, url: ""))
                            library.update(q, change: "Added creator link"); linkHandle = ""
                        }.disabled(linkHandle.isEmpty)
                    }
                }
                Section("Media (\(media.items.filter { $0.profileID == p.id }.count))") {
                    let items = media.items.filter { $0.profileID == p.id }.prefix(12)
                    ScrollView(.horizontal) {
                        HStack { ForEach(Array(items)) { m in MediaThumb(item: m).frame(width: 80, height: 100) } }
                    }
                }
                Section("Notes") { TextField("Notes", text: bind(\.notes), axis: .vertical).lineLimit(3...8) }
                Section("Modification history") {
                    ForEach(Array(p.history.suffix(30).reversed().enumerated()), id: \.offset) { _, h in
                        HStack { Text(h.change).font(.caption); Spacer(); Text(h.date.formatted(date: .numeric, time: .shortened)).font(.caption2).foregroundStyle(.secondary) }
                    }
                }
            }
            .aphScreen(p.name)
            .onChange(of: pickerItems) { items in
                Task {
                    for item in items {
                        if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                            library.addReferenceImage(img.resized(maxDimension: 2048), to: library.profile(profileID) ?? p)
                        }
                    }
                    pickerItems = []
                }
            }
        } else {
            Text("Morph not found").aphScreen("Morph")
        }
    }
}

struct MediaThumb: View {
    @EnvironmentObject var media: MediaLibrary
    let item: MediaItem
    @State private var image: UIImage?
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let image { Image(uiImage: image).resizable().scaledToFill() } else {
                Rectangle().fill(Theme.burgundy).overlay(Image(systemName: item.kind == .audio ? "waveform" : "photo").foregroundStyle(Theme.roseGold))
            }
            if item.kind == .video { Image(systemName: "video.fill").font(.caption2).padding(4) }
            if item.transformed { Text("AI").font(.system(size: 9, weight: .black)).padding(3).background(Theme.burgundy).padding(4).frame(maxWidth: .infinity, alignment: .trailing) }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .task { image = media.thumbnail(for: item) }
    }
}
