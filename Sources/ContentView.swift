import SwiftUI

@main
struct TapApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

// MARK: - Модель сообщения

struct ChatMessage: Identifiable, Equatable, Codable {
    let id = UUID()
    var role: String   // "user" | "assistant"
    var text: String
}

// MARK: - Ответ API

struct APIResponse: Decodable {
    struct Choice: Decodable {
        struct Msg: Decodable { let role: String?; let content: String? }
        let message: Msg?
    }
    struct Err: Decodable { let message: String? }
    let choices: [Choice]?
    let error: Err?
}

// MARK: - Основной экран

struct ContentView: View {
    // Ключ и настройки — хранятся локально, переживают перезаход
    @AppStorage("apiKey") private var apiKey: String = ""
    @AppStorage("baseURL") private var baseURL: String = "https://api.openai.com/v1"
    @AppStorage("model") private var model: String = "gpt-4o-mini"
    @AppStorage("chatHistory") private var chatHistoryJSON: String = "[]"

    @State private var messages: [ChatMessage] = []
    @State private var input: String = ""
    @State private var loading = false
    @State private var errorText = ""
    @State private var showSettings = false

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                if apiKey.isEmpty {
                    noKeyView
                } else {
                    chatView
                }
            }
            .navigationTitle("AI Чат")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                }
            }
            .sheet(isPresented: $showSettings) { settingsView }
            .onAppear(perform: loadHistory)
        }
        .navigationViewStyle(.stack)
    }

    // MARK: Экран без ключа

    var noKeyView: some View {
        VStack(spacing: 16) {
            Image(systemName: "key.fill")
                .font(.system(size: 48))
                .foregroundColor(.accentColor)
            Text("Вставь свой API-ключ")
                .font(.title2.bold())
            Text("Ключ хранится только на этом телефоне и не теряется при перезапуске.")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button("Настройки") { showSettings = true }
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Чат

    var chatView: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(messages) { msg in
                            bubble(msg).id(msg.id)
                        }
                        if loading { ProgressView().padding() }
                    }
                    .padding(12)
                }
                .onChange(of: messages) { _ in
                    if let last = messages.last {
                        withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
            }
            if !errorText.isEmpty {
                Text(errorText)
                    .font(.caption)
                    .foregroundColor(.red)
                    .padding(.horizontal)
            }
            inputBar
        }
    }

    func bubble(_ msg: ChatMessage) -> some View {
        HStack {
            if msg.role == "user" { Spacer() }
            Text(msg.text)
                .padding(12)
                .background(msg.role == "user" ? Color.accentColor : Color(.systemGray5))
                .foregroundColor(msg.role == "user" ? .white : .primary)
                .clipShape(RoundedRectangle(cornerRadius: 16))
            if msg.role != "user" { Spacer() }
        }
        .padding(.horizontal, 4)
    }

    var inputBar: some View {
        HStack(spacing: 8) {
            TextField("Сообщение...", text: $input)
                .textFieldStyle(.roundedBorder)
                .onSubmit(send)
            Button {
                send()
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 32))
            }
            .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty || loading)
        }
        .padding(8)
    }

    // MARK: Настройки

    var settingsView: some View {
        NavigationView {
            Form {
                Section(header: Text("API-ключ")) {
                    SecureField("sk-...", text: $apiKey)
                }
                Section(header: Text("Провайдер (OpenAI-совместимый)")) {
                    TextField("Base URL", text: $baseURL)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                    TextField("Модель", text: $model)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                }
                Section {
                    Button("Очистить чат", role: .destructive) {
                        messages.removeAll()
                        saveHistory()
                    }
                }
                Section(footer: Text("Ключ хранится локально на устройстве (UserDefaults) и никуда не отправляется, кроме выбранного API.")) {
                    EmptyView()
                }
            }
            .navigationTitle("Настройки")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Готово") { showSettings = false }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    // MARK: История (локально)

    func loadHistory() {
        if let data = chatHistoryJSON.data(using: .utf8),
           let list = try? JSONDecoder().decode([ChatMessage].self, from: data) {
            messages = list
        }
    }

    func saveHistory() {
        if let data = try? JSONEncoder().encode(messages),
           let str = String(data: data, encoding: .utf8) {
            chatHistoryJSON = str
        }
    }

    // MARK: Отправка

    func send() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !loading, !apiKey.isEmpty else { return }
        input = ""
        errorText = ""
        messages.append(ChatMessage(role: "user", text: text))
        saveHistory()
        loading = true
        Task { await ask(text) }
    }

    func ask(_ text: String) async {
        // Срезаем историю до 20 сообщений, чтобы не раздувать запрос
        let history = messages.suffix(20).map { ["role": $0.role, "content": $0.text] }
        var req = URLRequest(url: URL(string: baseURL.trimmingCharacters(in: .whitespaces) + "/chat/completions")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.timeoutInterval = 90
        let body: [String: Any] = [
            "model": model,
            "messages": history,
            "temperature": 0.8
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let decoded = try? JSONDecoder().decode(APIResponse.self, from: data)
            if let err = decoded?.error?.message {
                await MainActor.run {
                    errorText = "Ошибка: \(err)"
                    loading = false
                }
                return
            }
            if let content = decoded?.choices?.first?.message?.content {
                await MainActor.run {
                    messages.append(ChatMessage(role: "assistant", text: content))
                    saveHistory()
                    loading = false
                }
            } else if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
                await MainActor.run {
                    errorText = "HTTP \(http.statusCode): \(String(data: data, encoding: .utf8)?.prefix(300) ?? "")"
                    loading = false
                }
            } else {
                await MainActor.run {
                    errorText = "Пустой ответ от API"
                    loading = false
                }
            }
        } catch {
            await MainActor.run {
                errorText = "Сеть: \(error.localizedDescription)"
                loading = false
            }
        }
    }
}
