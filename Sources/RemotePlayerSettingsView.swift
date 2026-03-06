import SwiftUI

struct RemotePlayerSettingsView: View {
    @State private var config = RemoteServerConfig.load()
    @State private var hostInput: String = ""
    @State private var portInput: String = ""
    @State private var saveMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Remote AV Server")
                .font(.system(size: 42, weight: .heavy))
                .foregroundColor(.white)

            Text("Server butonu bu ayarları kullanır. Aynı ağdaki Windows makinenin IP ve portunu gir.")
                .font(.title3.weight(.medium))
                .foregroundColor(.white.opacity(0.7))

            VStack(alignment: .leading, spacing: 14) {
                Text("Host")
                    .font(.headline)
                    .foregroundColor(.white.opacity(0.85))
                TextField("192.168.1.100", text: $hostInput)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(Color.white.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                Text("Port")
                    .font(.headline)
                    .foregroundColor(.white.opacity(0.85))
                TextField("8090", text: $portInput)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(Color.white.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .keyboardType(.numberPad)

                HStack(spacing: 10) {
                    Button("Kaydet") {
                        save()
                    }
                    .buttonStyle(.borderedProminent)

                    Button("Varsayılan") {
                        config = .defaults
                        hostInput = config.host
                        portInput = "\(config.port)"
                        save()
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(20)
            .background(Color.white.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

            if let saveMessage {
                Text(saveMessage)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white.opacity(0.82))
            }

            Spacer()
        }
        .padding(48)
        .background(Color.black.edgesIgnoringSafeArea(.all))
        .onAppear {
            config = RemoteServerConfig.load()
            hostInput = config.host
            portInput = "\(config.port)"
        }
    }

    private func save() {
        let host = hostInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let port = Int(portInput) ?? config.port
        guard !host.isEmpty else {
            saveMessage = "Host boş bırakılamaz."
            return
        }
        guard (1...65535).contains(port) else {
            saveMessage = "Port 1-65535 aralığında olmalı."
            return
        }
        config = RemoteServerConfig(host: host, port: port)
        config.persist()
        saveMessage = "Kaydedildi: http://\(config.host):\(config.port)"
    }
}
