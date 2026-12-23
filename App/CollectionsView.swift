import SwiftUI
import OpenBookCore

struct CollectionLink: View {
    let collection: SavedCollection

    var body: some View {
        NavigationLink(value: AppRoute.collection(collection.id)) {
            Label(collection.collectionName,
                  systemImage: collection.collectionVisibility == "private" ? "lock" : "bookmark")
        }
        .accessibilityValue(CollectionVisibility(rawValue: collection.collectionVisibility)?.title ?? "")
    }
}

struct CollectionPagingControls<Item: Identifiable & Sendable>: View where Item.ID == String {
    let pages: CollectionPages<Item>
    let load: (Bool) async -> Void

    var body: some View {
        if pages.isLoading {
            ProgressView()
        } else if let message = pages.errorMessage {
            Text(message).font(.footnote).foregroundStyle(.secondary)
            Button(pages.status == 422 ? "Ricarica dall’inizio" : "Riprova") {
                Task { await load(pages.retryFromStart) }
            }
            if pages.hasLoaded && !pages.retryFromStart {
                Button("Ricarica dall’inizio") { Task { await load(true) } }
            }
        } else if pages.next != nil {
            Button("Carica altri risultati") { Task { await load(false) } }
        }
    }
}

struct MyCollectionsView: View {
    @EnvironmentObject private var store: AppStore
    @State private var pages = CollectionPages<SavedCollection>()
    @State private var isCreating = false

    var body: some View {
        List {
            ForEach(pages.items) { CollectionLink(collection: $0) }
            if pages.hasLoaded && pages.items.isEmpty && pages.errorMessage == nil {
                ContentUnavailableView("Nessuna collezione", systemImage: "bookmark")
            }
            CollectionPagingControls(pages: pages, load: load)
        }
        .listStyle(.plain)
        .frame(maxWidth: FeedLayout.columnWidth)
        .frame(maxWidth: .infinity)
        .navigationTitle("Collezioni")
        .modifier(BackNavigation())
        .toolbar {
            Button("Nuova collezione", systemImage: "plus") { isCreating = true }
                .disabled(!pages.hasLoaded)
        }
        .sheet(isPresented: $isCreating) {
            CollectionEditor { _ in
                isCreating = false
                Task { await load(true) }
            }
        }
        .task { if !pages.hasLoaded { await load(true) } }
        .refreshable { await load(true) }
    }

    private func load(_ reset: Bool) async {
        await pages.load(reset: reset) { next in
            let session = store.sessionRevision
            let credentials = try await store.authorizedCredentials()
            try Task.checkCancellation()
            guard session == store.sessionRevision else { throw CancellationError() }
            let page = try await store.api.collections(source: .mine(), next: next, credentials: credentials)
            guard session == store.sessionRevision else { throw CancellationError() }
            return page
        }
    }
}

struct CollectionPicker: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let item: CollectionItem
    @State private var pages = CollectionPages<SavedCollection>()
    @State private var isCreating = false
    @State private var writeMessage: String?
    @State private var requiresReload = false
    @State private var isReconciling = false

    private var isChanging: Bool { store.collectionMembership.pending.contains(item) }

    var body: some View {
        NavigationStack {
            List {
                if let writeMessage {
                    Text(writeMessage).font(.footnote).foregroundStyle(.secondary)
                }
                if requiresReload {
                    Button("Rileggi le collezioni") { Task { await reconcile() } }
                        .disabled(isReconciling || pages.isLoading)
                }
                ForEach(pages.items) { collection in
                    Button {
                        if let saved = collection.collectionContainsItem { Task { await set(!saved, in: collection) } }
                    } label: {
                        HStack {
                            Label(collection.collectionName,
                                  systemImage: collection.collectionVisibility == "private" ? "lock" : "bookmark")
                            Spacer()
                            if collection.collectionContainsItem == true { Image(systemName: "checkmark").foregroundStyle(.tint) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isChanging || requiresReload || pages.isLoading || collection.collectionContainsItem == nil)
                    .accessibilityValue(collection.collectionContainsItem.map { $0 ? "Incluso" : "Da aggiungere" } ?? "Stato sconosciuto")
                }
                if !requiresReload { CollectionPagingControls(pages: pages, load: load).disabled(isChanging) }
                else if pages.isLoading || isReconciling { ProgressView() }
                else if let message = pages.errorMessage { Text(message).font(.footnote).foregroundStyle(.secondary) }
                if pages.hasLoaded {
                    Button("Nuova collezione", systemImage: "plus") { isCreating = true }
                        .disabled(isChanging || requiresReload)
                }
            }
            .navigationTitle("Salva in collezione")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fine") { dismiss() }.disabled(isChanging)
                }
            }
            .sheet(isPresented: $isCreating) {
                CollectionEditor(item: item) { _ in
                    isCreating = false
                    Task { await load(true) }
                }
            }
            .task { await load(true) }
        }
        .interactiveDismissDisabled(isChanging)
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 350)
        #endif
    }

    private func load(_ reset: Bool) async {
        if await loadPage(reset), reset { writeMessage = nil }
    }

    private func loadPage(_ reset: Bool) async -> Bool {
        await pages.load(reset: reset) { next in
            let session = store.sessionRevision
            let credentials = try await store.authorizedCredentials()
            try Task.checkCancellation()
            guard session == store.sessionRevision else { throw CancellationError() }
            let page = try await store.api.collections(source: .mine(item), next: next, credentials: credentials)
            guard session == store.sessionRevision else { throw CancellationError() }
            return page
        }
    }

    private func reconcile() async {
        guard !isReconciling else { return }
        isReconciling = true
        defer { isReconciling = false }
        guard await loadPage(true) else { return }
        if let id = item.postID {
            let refreshed = await store.collectionMembership.refreshBookmark(postID: id) { try await store.authorizedCredentials() }
            writeMessage = refreshed ? nil : "Collezioni aggiornate. Il segnalibro si aggiornerà alla prossima rilettura del post."
        } else {
            writeMessage = nil
        }
        requiresReload = false
    }

    private func set(_ saved: Bool, in collection: SavedCollection) async {
        writeMessage = nil
        do {
            let reconciled = try await store.collectionMembership.set(saved, item: item, collectionID: collection.id) {
                try await store.authorizedCredentials()
            }
            pages.confirmMembership(id: collection.id, saved: saved)
            if !reconciled { writeMessage = "Collezione aggiornata. Il segnalibro si aggiornerà alla prossima rilettura del post." }
        } catch is CancellationError { }
        catch {
            requiresReload = true
            writeMessage = error.localizedDescription
        }
    }
}

struct CollectionDetailView: View {
    @EnvironmentObject private var store: AppStore
    let collectionID: String
    @State private var collection: SavedCollection?
    @State private var people = CollectionPages<CollectionPerson>()
    @State private var isLoading = false
    @State private var isEditing = false
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if let collection {
                PostListView(source: .collection(collectionID), api: store.api, title: "Post",
                             isRefreshingHeader: isLoading, columnWidth: FeedLayout.columnWidth,
                             refreshHeader: refresh) {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            PersonReferenceLink(person: collection.collectionOwner)
                            if let description = collection.collectionDescription, !description.isEmpty {
                                MarkdownPostView(description)
                            }
                            if let errorMessage { Text(errorMessage).foregroundStyle(.secondary) }
                        }
                    }
                    if !people.items.isEmpty || people.isLoading || people.errorMessage != nil {
                        Section("Profili") {
                            ForEach(people.items) { member in CollectionMemberRow(member: member) }
                            CollectionPagingControls(pages: people, load: loadPeople)
                        }
                    }
                }
            } else if isLoading {
                ProgressView("Caricamento collezione…")
            } else {
                ContentUnavailableView {
                    Label("Collezione non disponibile", systemImage: "bookmark")
                } description: {
                    Text(errorMessage ?? "Impossibile caricare la collezione.")
                } actions: {
                    Button("Riprova") { Task { _ = await refresh() } }
                }
            }
        }
        .navigationTitle(collection?.collectionName ?? "Collezione")
        .modifier(BackNavigation())
        .toolbar {
            if collection?.isOwned(by: store.currentPersonID) == true {
                Button("Modifica collezione", systemImage: "pencil") { isEditing = true }
            }
        }
        .sheet(isPresented: $isEditing) {
            if let collection {
                CollectionEditor(collection: collection) { updated in
                    if let updated { self.collection = updated }
                    isEditing = false
                }
            }
        }
        .task { if collection == nil { _ = await refresh() } }
    }

    private func refresh() async -> Bool {
        guard !isLoading else { return false }
        isLoading = true
        errorMessage = nil
        let session = store.sessionRevision
        defer { isLoading = false }
        do {
            let credentials = try await store.authorizedCredentials()
            try Task.checkCancellation()
            guard session == store.sessionRevision else { return false }
            let fresh = try await store.api.collection(id: collectionID, credentials: credentials)
            try Task.checkCancellation()
            guard session == store.sessionRevision else { return false }
            collection = fresh
            await loadPeople(true)
            return session == store.sessionRevision && !Task.isCancelled
        } catch is CancellationError { return false }
        catch let error as URLError where error.code == .cancelled { return false }
        catch {
            guard session == store.sessionRevision, !Task.isCancelled else { return false }
            if case OpenBookError.http(let code, _) = error, [401, 403, 404].contains(code) { collection = nil }
            errorMessage = error.localizedDescription
            return false
        }
    }

    private func loadPeople(_ reset: Bool) async {
        await people.load(reset: reset) { next in
            let session = store.sessionRevision
            let credentials = try await store.authorizedCredentials()
            try Task.checkCancellation()
            guard session == store.sessionRevision else { throw CancellationError() }
            let followRevision = store.follows.revision
            let page = try await store.api.collectionPeople(id: collectionID, next: next, credentials: credentials)
            try Task.checkCancellation()
            guard session == store.sessionRevision else { throw CancellationError() }
            store.follows.ingest(page.items, ifRevision: followRevision)
            return page
        }
    }
}

private struct CollectionMemberRow: View {
    @EnvironmentObject private var store: AppStore
    let member: CollectionPerson

    var body: some View {
        let id = member.id.lowercased()
        VStack(alignment: .leading, spacing: 6) {
            PersonReferenceLink(person: member.person)
            if !member.person.isDeleted, let selfID = store.currentPersonID, id != selfID.lowercased() {
                if store.follows.pending.contains(id) {
                    ProgressView().controlSize(.small)
                } else if let error = store.follows.errors[id] {
                    Text(error).font(.footnote).foregroundStyle(.secondary)
                    Button("Aggiorna stato") {
                        Task { await store.follows.load(personID: id) { try await store.authorizedCredentials() } }
                    }
                    .buttonStyle(.borderless)
                } else {
                    switch (store.follows.states[id] ?? member.follow).status {
                    case .some(.none):
                        Button("Segui", systemImage: "person.badge.plus") {
                            Task {
                                store.follows.seed(member.follow, for: id)
                                await store.follows.toggle(personID: id, currentPersonID: selfID) { try await store.authorizedCredentials() }
                            }
                        }
                        .buttonStyle(.borderless)
                    case .some(.pending):
                        Label("Richiesta inviata", systemImage: "clock").foregroundStyle(.secondary)
                    case .some(.accepted):
                        Label("Segui già", systemImage: "person.crop.circle.badge.checkmark").foregroundStyle(.secondary)
                    case nil:
                        EmptyView()
                    }
                }
            }
        }
    }
}

private struct CollectionEditor: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let collection: SavedCollection?
    let item: CollectionItem?
    let didSave: (SavedCollection?) -> Void
    @State private var name = ""
    @State private var description = ""
    @State private var visibility: CollectionVisibility = .private
    @State private var isSaving = false
    @State private var needsReview = false
    @State private var errorMessage: String?
    @State private var confirmDiscard = false

    init(collection: SavedCollection? = nil, item: CollectionItem? = nil, didSave: @escaping (SavedCollection?) -> Void) {
        self.collection = collection
        self.item = item
        self.didSave = didSave
        _description = State(initialValue: collection?.collectionDescription ?? "")
        _visibility = State(initialValue: collection.flatMap { CollectionVisibility(rawValue: $0.collectionVisibility) } ?? .private)
    }

    private var knownVisibility: Bool {
        collection.map { CollectionVisibility(rawValue: $0.collectionVisibility) != nil } ?? true
    }
    private var hasChanges: Bool {
        if let collection {
            return description != (collection.collectionDescription ?? "") ||
                (knownVisibility && visibility.rawValue != collection.collectionVisibility)
        }
        return !name.isEmpty || visibility != .private
    }
    private var valid: Bool {
        if collection != nil { return description.unicodeScalars.count <= 2000 }
        return (1...100).contains(name.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let collection {
                    LabeledContent("Nome", value: collection.collectionName)
                    TextField("Descrizione", text: $description, axis: .vertical).lineLimit(3...8)
                } else {
                    TextField("Nome", text: $name)
                }
                if knownVisibility {
                    Picker("Visibilità", selection: $visibility) {
                        ForEach(CollectionVisibility.allCases) { Text($0.title).tag($0) }
                    }
                    if visibility == .public {
                        Text("Una collezione pubblica è visibile ad altri profili e può essere condivisa con altre istanze.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if let errorMessage { Text(errorMessage).font(.footnote).foregroundStyle(.secondary) }
            }
            .disabled(isSaving)
            .navigationTitle(collection == nil ? "Nuova collezione" : "Modifica collezione")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annulla") { if hasChanges { confirmDiscard = true } else { dismiss() } }.disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(collection == nil ? "Crea" : "Salva") { Task { await save() } }
                        .disabled(!valid || !hasChanges || isSaving || needsReview)
                }
            }
            .confirmationDialog("Scartare le modifiche?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Scarta modifiche", role: .destructive) { dismiss() }
            }
        }
        .interactiveDismissDisabled(hasChanges || isSaving)
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 300)
        #endif
    }

    private func save() async {
        guard !isSaving, !needsReview else { return }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            let updated: SavedCollection?
            if let collection {
                let newVisibility = knownVisibility && visibility.rawValue != collection.collectionVisibility ? visibility : nil
                updated = try await store.collectionMembership.update(collection, description: description.isEmpty ? nil : description,
                                                                       descriptionChanged: description != (collection.collectionDescription ?? ""),
                                                                       visibility: newVisibility, personID: store.currentPersonID) {
                    try await store.authorizedCredentials()
                }
            } else {
                updated = try await store.collectionMembership.create(name: name, visibility: visibility, item: item) {
                    try await store.authorizedCredentials()
                }
            }
            didSave(updated)
        } catch is CancellationError { }
        catch {
            if case OpenBookError.http(let code, _) = error, (400..<500).contains(code) {
                errorMessage = error.localizedDescription
            } else {
                needsReview = true
                errorMessage = "Esito non confermato. Controlla le collezioni prima di riprovare. \(error.localizedDescription)"
            }
        }
    }
}
