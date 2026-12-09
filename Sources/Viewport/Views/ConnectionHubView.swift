import RDPKit
import SwiftUI

struct ConnectionHubView: View {
    private let profileStore = ConnectionProfileStore()
    private let keychainStore = KeychainStore()

    @EnvironmentObject private var coordinator: WindowCoordinator

    @State private var profiles: [ConnectionProfile] = []
    @State private var selectedProfileID: UUID?
    @State private var searchText = ""
    @State private var hasLoadedInitialProfiles = false

    // Form fields
    @State private var name = ""
    @State private var host = ""
    @State private var port = "3389"
    @State private var username = ""
    @State private var domain = ""
    @State private var password = ""
    @State private var showPassword = false
    @State private var rememberPassword = false
    @State private var acceptUntrustedCertificates = false
    @State private var clipboardEnabled = true
    @State private var audioEnabled = true
    @State private var useMacKeyboardLayout = false

    @State private var errorMessage: String?
    @State private var showSavedIndicator = false
    @State private var savedIndicatorTask: Task<Void, Never>?

    var body: some View {
        NavigationSplitView {
            sidebarContent
                .navigationSplitViewColumnWidth(min: 230, ideal: 255, max: 310)
        } detail: {
            detailContent
        }
        .onAppear {
            loadInitialProfiles()
        }
        .onChange(of: selectedProfileID) { _, newValue in
            applySelectedProfile(id: newValue)
        }
        .onChange(of: coordinator.newConnectionCounter) { _, _ in
            _ = coordinator.consumePendingNewConnection()
            startNewConnection()
        }
    }

    // MARK: - Sidebar

    private var filteredProfiles: [ConnectionProfile] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            return profiles
        }
        return profiles.filter { profile in
            profile.displayTitle.localizedCaseInsensitiveContains(query)
                || profile.host.localizedCaseInsensitiveContains(query)
                || profile.username.localizedCaseInsensitiveContains(query)
        }
    }

    private var sidebarContent: some View {
        VStack(spacing: 0) {
            if !profiles.isEmpty {
                searchField
                    .padding(.horizontal, 10)
                    .padding(.top, 8)
                    .padding(.bottom, 6)
            }

            if filteredProfiles.isEmpty {
                sidebarEmptyState
            } else {
                List(selection: $selectedProfileID) {
                    ForEach(filteredProfiles) { profile in
                        ProfileRow(
                            profile: profile,
                            isActive: coordinator.activeProfileIDs.contains(profile.id)
                        )
                        .tag(Optional(profile.id))
                        .contextMenu {
                            Button("Connect") {
                                connect(profile: profile)
                            }
                            Button("Duplicate") {
                                duplicate(profile)
                            }
                            Divider()
                            Button("Delete", role: .destructive) {
                                delete(profile)
                            }
                        }
                        .onTapGesture(count: 2) {
                            connect(profile: profile)
                        }
                    }
                }
                .listStyle(.sidebar)
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(action: startNewConnection) {
                    Label("New Connection", systemImage: "plus")
                }
                .help("New Connection (⌘N)")
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .font(.caption)
            TextField("Search connections", text: $searchText)
                .textFieldStyle(.plain)
                .font(.callout)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .font(.caption)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 7))
    }

    private var sidebarEmptyState: some View {
        VStack(spacing: 12) {
            Spacer()
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.primary.opacity(0.06))
                .frame(width: 44, height: 44)
                .overlay {
                    Image(systemName: profiles.isEmpty ? "desktopcomputer" : "magnifyingglass")
                        .font(.system(size: 20, weight: .regular))
                        .foregroundStyle(.secondary)
                }
            Text(profiles.isEmpty ? "No Saved Connections" : "No Matches")
                .font(.headline)
                .foregroundStyle(.secondary)
            Text(profiles.isEmpty
                ? "Saved hosts appear here for one-click access."
                : "Try a different name, host, or username.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Detail Pane

    private var detailContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                heroHeader
                serverCard
                credentialsCard
                securityAndOptionsCard
                if let errorMessage {
                    errorBanner(errorMessage)
                }
                footerActions
            }
            .frame(maxWidth: 540, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var currentPreviewTitle: String {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedName.isEmpty {
            return trimmedName
        }
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedHost.isEmpty {
            return trimmedHost
        }
        return String(localized: "New Connection")
    }

    private var currentPreviewSubtitle: String {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty else {
            return String(localized: "Enter a server address to connect")
        }
        let trimmedUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedUser.isEmpty ? trimmedHost : "\(trimmedUser)@\(trimmedHost)"
    }

    private var heroHeader: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.accentColor.opacity(0.22),
                                Color.accentColor.opacity(0.10)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 44, height: 44)
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .stroke(Color.accentColor.opacity(0.25), lineWidth: 1)
                    )
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(Color.accentColor)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(currentPreviewTitle)
                    .font(.title2.weight(.semibold))
                    .lineLimit(1)
                Text(currentPreviewSubtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Button(action: connectFromForm) {
                Label("Connect", systemImage: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private var serverCard: some View {
        SettingsCard(title: "Server") {
            SettingsRow(label: "Name") {
                TextField("Optional (e.g. Home Lab)", text: $name)
                    .textFieldStyle(.plain)
            }
            CardDivider()
            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    Text("Host")
                        .foregroundStyle(.secondary)
                        .frame(width: 84, alignment: .leading)
                    TextField("Hostname, IP, or host:port", text: $host)
                        .textFieldStyle(.plain)
                        .onSubmit(connectFromForm)
                }
                Rectangle()
                    .fill(Color.primary.opacity(0.10))
                    .frame(width: 1, height: 18)
                HStack(spacing: 8) {
                    Text("Port")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                    TextField(text: $port, prompt: Text(verbatim: "3389")) {
                        EmptyView()
                    }
                    .textFieldStyle(.plain)
                        .monospacedDigit()
                        .multilineTextAlignment(.trailing)
                        .frame(width: 48)
                        .onSubmit(connectFromForm)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    private var credentialsCard: some View {
        let hasUsername = !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return SettingsCard(title: "Credentials") {
            SettingsRow(label: "Username") {
                TextField("Username or DOMAIN\\user", text: $username)
                    .textFieldStyle(.plain)
            }
            CardDivider()
            HStack(spacing: 8) {
                Text("Password")
                    .foregroundStyle(.secondary)
                    .frame(width: 84, alignment: .leading)
                Group {
                    if showPassword {
                        TextField("Optional", text: $password)
                    } else {
                        SecureField("Optional", text: $password)
                    }
                }
                .textFieldStyle(.plain)
                .onSubmit(connectFromForm)

                Button {
                    showPassword.toggle()
                } label: {
                    Image(systemName: showPassword ? "eye.slash" : "eye")
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(showPassword ? "Hide password" : "Show password")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            CardDivider()
            SettingsRow(label: "Domain") {
                TextField("Optional", text: $domain)
                    .textFieldStyle(.plain)
            }
            CardDivider()
            ToggleRow(
                icon: "key.fill",
                iconColor: rememberPassword && hasUsername ? .accentColor : .secondary,
                title: "Save password in Keychain",
                subtitle: "Saved in your macOS Keychain after signing in.",
                isOn: $rememberPassword,
                isDisabled: !hasUsername
            )
        }
    }

    private var securityAndOptionsCard: some View {
        SettingsCard(title: "Security & Experience") {
            ToggleRow(
                icon: acceptUntrustedCertificates ? "exclamationmark.shield.fill" : "lock.shield.fill",
                iconColor: acceptUntrustedCertificates ? .orange : .secondary,
                title: "Accept untrusted certificates",
                subtitle: "Skip warnings for self-signed or unverified servers.",
                isOn: $acceptUntrustedCertificates
            )

            CardDivider()

            ToggleRow(
                icon: "doc.on.clipboard",
                iconColor: clipboardEnabled ? .accentColor : .secondary,
                title: "Share clipboard",
                isOn: $clipboardEnabled
            )

            CardDivider()

            ToggleRow(
                icon: "speaker.wave.2.fill",
                iconColor: audioEnabled ? .accentColor : .secondary,
                title: "Play remote audio",
                isOn: $audioEnabled
            )

            CardDivider()

            ToggleRow(
                icon: "keyboard",
                iconColor: useMacKeyboardLayout ? .accentColor : .secondary,
                title: "Use Mac keyboard layout",
                subtitle: "Type using your Mac's keyboard layout instead of the remote server's.",
                isOn: $useMacKeyboardLayout
            )
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            Text(message)
                .font(.callout)
                .foregroundStyle(.primary)
            Spacer()
        }
        .padding(12)
        .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.red.opacity(0.25), lineWidth: 1)
        )
    }

    private var footerActions: some View {
        HStack(spacing: 12) {
            if let selectedProfile = profiles.first(where: { $0.id == selectedProfileID }) {
                Button(role: .destructive) {
                    delete(selectedProfile)
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .buttonStyle(.bordered)
            } else {
                Text(host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "Enter a host to connect"
                    : "Press ⌘↩ to connect")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            Spacer()

            if showSavedIndicator {
                Label("Saved", systemImage: "checkmark.circle.fill")
                    .font(.callout)
                    .foregroundStyle(.green)
                    .transition(.opacity)
            }

            Button(selectedProfileID == nil ? "Save Connection" : "Save Changes") {
                saveFromForm()
            }
            .buttonStyle(.bordered)
            .disabled(host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.top, 4)
    }
}

// MARK: - Actions

private extension ConnectionHubView {
    func loadInitialProfiles() {
        profiles = profileStore.load()
        if coordinator.consumePendingNewConnection() {
            hasLoadedInitialProfiles = true
            startNewConnection()
            return
        }
        guard !hasLoadedInitialProfiles else {
            return
        }
        hasLoadedInitialProfiles = true
        if selectedProfileID == nil, let first = profiles.first {
            selectedProfileID = first.id
        }
    }

    func startNewConnection() {
        selectedProfileID = nil
        name = ""
        host = ""
        port = "3389"
        username = ""
        domain = ""
        password = ""
        showPassword = false
        rememberPassword = false
        acceptUntrustedCertificates = false
        clipboardEnabled = true
        audioEnabled = true
        useMacKeyboardLayout = false
        errorMessage = nil
    }

    func applySelectedProfile(id: UUID?) {
        errorMessage = nil
        guard let id, let profile = profiles.first(where: { $0.id == id }) else {
            return
        }
        name = profile.name
        host = profile.host
        port = String(profile.port)
        username = profile.username
        domain = profile.domain
        rememberPassword = profile.rememberPassword
        acceptUntrustedCertificates = profile.acceptUntrustedCertificates
        clipboardEnabled = profile.clipboardEnabled
        audioEnabled = profile.audioEnabled
        useMacKeyboardLayout = profile.useMacKeyboardLayout
        showPassword = false
        password = (try? keychainStore.password(for: profile.identity)) ?? ""
    }

    func buildValidatedProfile(existingID: UUID?, lastConnectedAt: Date?) throws -> ConnectionProfile {
        let target = try HostPortParser.parse(hostInput: host, portInput: port)
        let trimmedUsername = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDomain = domain.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = try RDPCredentials.validated(
            username: trimmedUsername,
            domain: trimmedDomain,
            password: password
        )
        return ConnectionProfile(
            id: existingID ?? UUID(),
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            host: target.host,
            port: target.port,
            username: trimmedUsername,
            domain: trimmedDomain,
            acceptUntrustedCertificates: acceptUntrustedCertificates,
            clipboardEnabled: clipboardEnabled,
            audioEnabled: audioEnabled,
            useMacKeyboardLayout: useMacKeyboardLayout,
            rememberPassword: trimmedUsername.isEmpty ? false : rememberPassword,
            lastConnectedAt: lastConnectedAt,
            updatedAt: Date()
        )
    }

    @discardableResult
    func saveFromForm(lastConnectedAt: Date? = nil) -> ConnectionProfile? {
        errorMessage = nil
        do {
            let existing = profiles.first(where: { $0.id == selectedProfileID })
            let profile = try buildValidatedProfile(
                existingID: existing?.id,
                lastConnectedAt: lastConnectedAt ?? existing?.lastConnectedAt
            )
            if !profile.rememberPassword {
                _ = try? keychainStore.deletePassword(for: profile.identity)
            } else if !password.isEmpty {
                try? keychainStore.savePassword(password, for: profile.identity)
            }
            profiles = profileStore.save(profile)
            selectedProfileID = profile.id
            host = profile.host
            port = String(profile.port)
            flashSavedIndicator()
            return profile
        } catch {
            errorMessage = String(describing: error)
            return nil
        }
    }

    func connectFromForm() {
        errorMessage = nil
        do {
            let existing = profiles.first(where: { $0.id == selectedProfileID })
            let profile = try buildValidatedProfile(
                existingID: existing?.id,
                lastConnectedAt: Date()
            )
            if existing != nil {
                profiles = profileStore.save(profile)
            }
            let draft = ConnectionDraft(
                profileID: existing?.id,
                name: profile.name,
                host: profile.host,
                port: profile.port,
                username: profile.username,
                domain: profile.domain,
                password: password,
                acceptUntrustedCertificates: profile.acceptUntrustedCertificates,
                clipboardEnabled: profile.clipboardEnabled,
                audioEnabled: profile.audioEnabled,
                useMacKeyboardLayout: profile.useMacKeyboardLayout,
                rememberPassword: profile.rememberPassword
            )
            coordinator.openSession(draft: draft)
        } catch {
            errorMessage = String(describing: error)
        }
    }

    func connect(profile: ConnectionProfile) {
        selectedProfileID = profile.id
        var updated = profile
        updated.lastConnectedAt = Date()
        profiles = profileStore.save(updated)
        let savedPassword = (try? keychainStore.password(for: updated.identity)) ?? ""
        let draft = ConnectionDraft(profile: updated, password: savedPassword)
        coordinator.openSession(draft: draft)
    }

    func duplicate(_ profile: ConnectionProfile) {
        var copy = profile
        copy.id = UUID()
        copy.name = String(
            localized: "\(profile.displayTitle) Copy",
            comment: "Default name when duplicating a saved connection profile"
        )
        copy.lastConnectedAt = nil
        copy.updatedAt = Date()
        profiles = profileStore.save(copy)
        selectedProfileID = copy.id
    }

    func delete(_ profile: ConnectionProfile) {
        let remaining = profiles.filter {
            $0.id != profile.id && $0.identity.credentialAccountName == profile.identity.credentialAccountName
        }
        if remaining.isEmpty {
            _ = try? keychainStore.deletePassword(for: profile.identity)
        }
        profiles = profileStore.delete(id: profile.id)
        if selectedProfileID == profile.id {
            if let next = profiles.first {
                selectedProfileID = next.id
            } else {
                startNewConnection()
            }
        }
    }

    func flashSavedIndicator() {
        savedIndicatorTask?.cancel()
        withAnimation(.easeInOut(duration: 0.2)) {
            showSavedIndicator = true
        }
        savedIndicatorTask = Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else {
                return
            }
            withAnimation(.easeInOut(duration: 0.2)) {
                showSavedIndicator = false
            }
        }
    }
}
