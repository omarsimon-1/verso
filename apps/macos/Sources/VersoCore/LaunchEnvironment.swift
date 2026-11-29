import Foundation

/// Resolves vault, config, socket, and Keychain scoping for normal vs `--demo` launches.
/// Ensures demo mode is completely isolated from the user's real journal, settings, socket, and Keychain items.
public struct VersoLaunchEnvironment: Equatable, Sendable {
    public let isDemo: Bool
    public let vaultDir: URL
    public let configDir: URL
    public let socketPath: URL

    public init(isDemo: Bool, vaultDir: URL, configDir: URL, socketPath: URL) {
        self.isDemo = isDemo
        self.vaultDir = vaultDir
        self.configDir = configDir
        self.socketPath = socketPath
    }

    public static func resolve(
        arguments: [String] = CommandLine.arguments,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDir: String = NSHomeDirectory()
    ) -> VersoLaunchEnvironment {
        let isDemo = arguments.contains("--demo")
        let homeURL = URL(fileURLWithPath: homeDir, isDirectory: true)

        let vaultDir: URL = {
            if let envVault = environment["VERSO_DIR"], !envVault.isEmpty {
                return URL(fileURLWithPath: envVault, isDirectory: true)
            }
            if isDemo {
                return homeURL.appendingPathComponent("Sites/verso/demo-vault", isDirectory: true)
            }
            if let xdg = environment["XDG_DATA_HOME"], !xdg.isEmpty {
                return URL(fileURLWithPath: xdg, isDirectory: true).appendingPathComponent("verso", isDirectory: true)
            }
            return homeURL.appendingPathComponent(".local/share/verso", isDirectory: true)
        }()

        let configDir: URL = {
            if let envCfg = environment["VERSO_CONFIG_DIR"], !envCfg.isEmpty {
                return URL(fileURLWithPath: envCfg, isDirectory: true)
            }
            if isDemo {
                return homeURL.appendingPathComponent("Sites/verso/demo-config", isDirectory: true)
            }
            if let xdg = environment["XDG_CONFIG_HOME"], !xdg.isEmpty {
                return URL(fileURLWithPath: xdg, isDirectory: true).appendingPathComponent("verso", isDirectory: true)
            }
            return homeURL.appendingPathComponent(".config/verso", isDirectory: true)
        }()

        let socketPath: URL = {
            let defaultBase: URL = {
                if let xdg = environment["XDG_RUNTIME_DIR"], !xdg.isEmpty {
                    return URL(fileURLWithPath: xdg, isDirectory: true)
                }
                return homeURL.appendingPathComponent("Library/Caches/Verso", isDirectory: true)
            }()
            if let envSock = environment["VERSO_SOCKET"], !envSock.isEmpty {
                if envSock.hasPrefix("/") {
                    return URL(fileURLWithPath: envSock)
                }
                return defaultBase.appendingPathComponent(envSock)
            }
            let name = isDemo ? "verso-demo.sock" : "verso.sock"
            return defaultBase.appendingPathComponent(name)
        }()

        return VersoLaunchEnvironment(
            isDemo: isDemo,
            vaultDir: vaultDir,
            configDir: configDir,
            socketPath: socketPath
        )
    }

    /// Distinct Keychain account so demo mode never reads or overwrites a real journal's Touch ID item.
    public func keychainAccount(vaultID: String) -> String {
        guard !vaultID.isEmpty else { return "" }
        return isDemo ? "demo-\(vaultID)" : vaultID
    }

    /// Propagates isolated paths into process environment so the Rust FFI (`config::dir`,
    /// `ipc::socket_path`, `vault::default_dir`, and `_after-lock` child process) agree 100%.
    public func applyToProcessEnvironment() {
        if isDemo {
            setenv("VERSO_DIR", vaultDir.path, 1)
            setenv("VERSO_CONFIG_DIR", configDir.path, 1)
            setenv("VERSO_SOCKET", socketPath.path, 1)
        }
    }
}
