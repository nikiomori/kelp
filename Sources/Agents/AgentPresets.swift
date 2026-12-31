import Core
import Foundation

extension AgentManifest {
    /// Ways to run each agent through another provider, as environment variables the agent's docs define.
    static let claudeProviders: [Provider] = [
        .init("Anthropic API Key", ["ANTHROPIC_API_KEY="]),
        .init("Amazon Bedrock", ["CLAUDE_CODE_USE_BEDROCK=1", "AWS_REGION=us-east-1", "AWS_PROFILE=default"]),
        .init(
            "Google Vertex AI", ["CLAUDE_CODE_USE_VERTEX=1", "CLOUD_ML_REGION=us-east5", "ANTHROPIC_VERTEX_PROJECT_ID="]
        ),
        .init("Gateway (LiteLLM, Ollama…)", ["ANTHROPIC_BASE_URL=http://localhost:4000", "ANTHROPIC_AUTH_TOKEN="])
    ]
    static let codexProviders: [Provider] = [
        .init("OpenAI API Key", ["OPENAI_API_KEY="]),
        .init(
            "OpenAI-compatible Endpoint (OpenRouter…)",
            ["OPENAI_BASE_URL=https://openrouter.ai/api/v1", "OPENAI_API_KEY="])
    ]
    static let geminiProviders: [Provider] = [
        .init("Gemini API Key", ["GEMINI_API_KEY="]),
        .init(
            "Google Vertex AI",
            ["GOOGLE_GENAI_USE_VERTEXAI=true", "GOOGLE_CLOUD_PROJECT=", "GOOGLE_CLOUD_LOCATION=us-central1"])
    ]

    /// The effort levels Claude Code, Codex and Antigravity all take (2026-11).
    static let efforts = ["low", "medium", "high", "xhigh", "max"]
    /// What stops a turn where one Esc doesn't: the first asks for another, or does nothing. Pressed in the agents
    /// themselves, but for Amp (its manual says it), Goose and Aider (their source does).
    private static let escTwice = ["\u{1B}", "\u{1B}"], ctrlC = ["\u{03}"]

    /// The agents Kelp knows, as their own docs describe them: how each one starts, resumes, reports and installs. An
    /// agent's npm package says which version is newest.
    public static let presets: [AgentManifest] = [
        .init(
            id: Session.claudeAgent, name: "Claude Code", command: "claude", hooks: .settingsFlag("--settings"),
            modelFlag: "--model", models: ["opus", "sonnet", "haiku", "fable"],
            effortArgs: Dictionary(uniqueKeysWithValues: efforts.map { ($0, ["--effort", $0]) }),
            autoAnswers: [trust], resumeArgs: ["--continue"], pluginDirFlag: "--plugin-dir",
            contextFlag: "--append-system-prompt",
            sessionIdFlag: "--session-id", resumeIdFlag: "--resume",
            install: "curl -fsSL https://claude.ai/install.sh | bash", update: "claude update",
            npm: "@anthropic-ai/claude-code", about: "Anthropic’s coding agent", color: "#D97857", apps: ["Claude"],
            site: "claude.ai", featured: 0, transcript: .claude, limitScreen: .claude, givesBack: .taken,
            pictures: .named, profiles: true, providers: claudeProviders),
        // Codex runs its conversation in its own process, which ends with the tab. In Codex's shared background server
        // (0.157 on), the conversation would run on after the tab closed, and a Codex started with -c (not on that
        // server) couldn't open it again. The update question is off, because it shows before the prompt and the prompt
        // waits behind it, and Kelp offers updates itself.
        .init(
            id: Session.codexAgent, name: "Codex", command: "codex",
            args: ["--no-daemon", "-c", "check_for_update_on_startup=false"], hooks: .codexConfig,
            modelFlag: "-m", models: ["gpt-6-luna", "gpt-5.6-terra", "gpt-5.6-luna"],
            effortArgs: Dictionary(
                uniqueKeysWithValues: efforts.map { ($0, ["-c", "model_reasoning_effort=\($0)"]) }),
            autoAnswers: [trust], resumeArgs: ["resume", "--last"], resumeIdFlag: "resume",
            install: "npm install -g @openai/codex", update: "npm install -g @openai/codex@latest",
            npm: "@openai/codex", about: "OpenAI’s coding agent", color: "#262626", apps: ["ChatGPT", "Codex"],
            site: "chatgpt.com", featured: 1, transcript: .codex, limitScreen: .codex, pictures: .bare, profiles: true,
            providers: codexProviders),
        .init(
            id: "opencode", name: "OpenCode", command: "opencode", hooks: .pluginDir(env: "OPENCODE_CONFIG_DIR"),
            modelFlag: "-m",
            resumeArgs: ["--continue"], resumeIdFlag: "--session",
            install: "curl -fsSL https://opencode.ai/install | bash", update: "opencode upgrade", npm: "@opencode/cli",
            about: "Open source, works with any model provider", site: "opencode.ai", featured: 3,
            stopKeys: escTwice, givesBack: .taken, pictures: .named),
        .init(
            // Its menus' cursor is a dot: "Apply this change?  ● 1. Allow once".
            id: "gemini", name: "Gemini CLI", command: "gemini", waitingPatterns: defaultWaiting + [#"● ?1\."#],
            modelFlag: "-m",
            models: ["gemini-2.5-pro", "gemini-2.5-flash"],
            autoAnswers: [trust],
            install: "npm install -g @google/gemini-cli", update: "npm install -g @google/gemini-cli@latest",
            npm: "@google/gemini-cli",
            about: "Google’s agent for Code Assist and API keys: Antigravity took over free and AI Pro plans",
            color: "#007AFF", site: "gemini.google.com", providers: geminiProviders),
        .init(
            // Cursor Agent's permission dialogs have "Skip (esc or n)", for a file "Reject & propose changes (esc or n
            // or p)", and for a deletion "Keep (n)".
            // Its installer runs again as the update, because `cursor-agent update` fails once the sign-in has expired.
            id: "cursor", name: "Cursor Agent", command: "cursor-agent",
            waitingPatterns: defaultWaiting + [#"\(esc or n\b"#, #"Keep \(n\)"#], modelFlag: "--model",
            autoAnswers: [trust],
            resumeArgs: ["resume"], resumeIdFlag: "--resume",
            install: "curl https://cursor.com/install -fsS | bash",
            update: "curl https://cursor.com/install -fsS | bash",
            newestAt: "https://cursor.com/install",
            about: "Cursor’s agent in the terminal", color: "#262626", apps: ["Cursor"], site: "cursor.com",
            featured: 4,
            limitScreen: .cursor, stopKeys: ctrlC),
        // Each Pi tab gets its own conversation (`--session-id`), not the folder's latest, because two tabs in one
        // folder resumed the same conversation.
        // Kelp's skills are passed with `--skill <plugin folder>`, and Pi finds the SKILL.md files below it. When they
        // sat in the project's `.agents/skills`, Pi asked whether to trust every folder it opened.
        // Pi and Antigravity report through OSC 7501 only if Kelp's reply to their probe arrives before the terminal's
        // DA reply. Their variables make them report anyway. Pi's installer runs again as the update, because it
        // fetches Node when Node is missing, which npm wouldn't.
        .init(
            id: "pi", name: "Pi", command: "pi", env: ["PI_PROGRAM_STATUS": "1"], modelFlag: "--model",
            resumeArgs: ["--continue"], pluginDirFlag: "--skill", extensionFlag: "-e", sessionIdFlag: "--session-id",
            resumeIdFlag: "--session",
            install: "curl -fsSL https://pi.dev/install.sh | sh", update: "curl -fsSL https://pi.dev/install.sh | sh",
            npm: "@earendil-works/pi-coding-agent", about: "A minimal, extensible terminal agent, any model",
            site: "pi.dev", transcript: .pi),
        .init(
            id: "amp", name: "Amp", command: "amp",
            install: "npm install -g @ampcode/cli", update: "npm install -g @ampcode/cli@latest",
            npm: "@ampcode/cli", about: "Sourcegraph’s agent", site: "ampcode.com", stopKeys: escTwice),
        // A hand-off opens a session file (`--session` / `--resume <file>`), so a wake goes on in that file, not in the
        // folder's latest conversation.
        .init(
            id: "omp", name: "oh-my-pi", command: "omp", modelFlag: "--model", resumeArgs: ["--continue"],
            extensionFlag: "-e", resumeIdFlag: "--resume",
            install: "curl -fsSL https://omp.sh/install | sh", update: "omp update", npm: "@oh-my-pi/pi-coding-agent",
            about: "Pi with an IDE’s tools wired in, any model", site: "omp.sh", transcript: .pi, givesBack: .taken,
            pictures: .bare),
        .init(
            id: "fx", name: "fx", command: "fx", hooks: .herdr, modelFlag: "--model", resumeArgs: ["--continue"],
            resumeIdFlag: "--resume", install: "curl -fsSL https://fx.sh/setup.sh | bash", update: "fx upgrade",
            newestAt: "https://releases.fx.sh/latest.txt",
            about: "Vercel’s small native agent, any model", site: "fx.sh", stopKeys: escTwice, pictures: .named),
        // Other agents people run. Kelp offers whichever of these actually work on this Mac (AgentAvailability).
        // Grok's installer runs again as the update.
        .init(
            id: "grok", name: "Grok", command: "grok", modelFlag: "--model", resumeArgs: ["--continue"],
            sessionIdFlag: "--session-id", resumeIdFlag: "--resume",
            install: "curl -fsSL https://x.ai/cli/install.sh | bash",
            update: "curl -fsSL https://x.ai/cli/install.sh | bash", newestAt: "https://x.ai/cli/stable",
            about: "xAI’s coding agent", color: "#262626",
            apps: ["Grok"], site: "grok.com", stopKeys: ctrlC, pictures: .bare),
        .init(
            id: "antigravity", name: "Antigravity", command: "agy", env: ["AGY_CLI_OSC7501": "on"],
            modelFlag: "--model",
            effortArgs: Dictionary(uniqueKeysWithValues: efforts.map { ($0, ["--effort", $0]) }),
            resumeArgs: ["--continue"], resumeIdFlag: "--conversation",
            install: "curl -fsSL https://antigravity.google/cli/install.sh | bash",
            about: "Google’s Antigravity agent in the terminal", apps: ["Antigravity"], site: "antigravity.google",
            featured: 2, pictures: .unread),   // no update command, as it updates itself while it runs
        .init(
            id: "qwen", name: "Qwen Code", command: "qwen",
            hooks: .settingsFile(
                env: "QWEN_CODE_SYSTEM_SETTINGS_PATH", replaces: "/Library/Application Support/QwenCode/settings.json"),
            modelFlag: "--model", resumeArgs: ["--continue"], resumeIdFlag: "--resume",
            install: "npm install -g @qwen-code/qwen-code", update: "qwen update",
            npm: "@qwen-code/qwen-code", about: "Alibaba’s open source agent", site: "qwen.ai", givesBack: .copied,
            pictures: .bare),
        .init(
            // Kimi reports through OSC 7501 like Pi (the same terminal code), and the variable makes it report even
            // when the terminal's DA reply comes first.
            // Limit: the older Kimi CLI 1.x, in Python, has no `upgrade`, so its update fails and ends in a terminal.
            id: "kimi", name: "Kimi", command: "kimi", env: ["PI_PROGRAM_STATUS": "1"], modelFlag: "--model",
            autoAnswers: [trust], resumeArgs: ["--continue"],
            install: "curl -fsSL https://code.kimi.com/kimi-code/install.sh | bash", update: "kimi upgrade",
            npm: "@moonshot-ai/kimi-code", about: "Moonshot AI’s coding agent", apps: ["Kimi"], site: "kimi.com"),
        // Muse reports through OSC 7501 once Kelp answers its probe. It has no update command, because its launcher
        // looks for a new version itself, at most once an hour, when Muse starts.
        // Limit: a chat closed before its first message has nothing for `resume --last` to find, and Muse says so and
        // ends, or takes the folder's latest. It has no option to name a new conversation.
        // It draws whole frames only in a terminal it knows by its name, and Kelp's is Ghostty's.
        .init(
            id: "muse", name: "Muse", command: "muse", env: ["TERM_PROGRAM": "ghostty"], modelFlag: "--model",
            effortArgs: Dictionary(uniqueKeysWithValues: efforts.map { ($0, ["--reasoning-effort", $0]) }),
            resumeArgs: ["resume", "--last"], resumeIdFlag: "resume",
            install: "curl -fsSL https://dev.meta.ai/install.sh | bash",
            about: "Meta’s coding agent", site: "dev.meta.ai", givesBack: .taken, pictures: .named),
        .init(
            // Kilo stays off a running `kilo daemon`, because its server, and so Kelp's plugin, would run in the
            // daemon's environment. Its update question is off, because it comes over the field a second after the
            // start and takes what is typed there, and Kelp offers updates itself.
            id: "kilo", name: "Kilo Code", command: "kilo",
            env: ["KILO_NO_DAEMON": "1", "KILO_DISABLE_AUTOUPDATE": "1"], hooks: .pluginDir(env: "KILO_CONFIG_DIR"),
            modelFlag: "--model",
            resumeArgs: ["--continue"], resumeIdFlag: "--session",
            install: "npm install -g @kilocode/cli", update: "kilo upgrade", npm: "@kilocode/cli",
            about: "Open source agent, any model provider", site: "kilo.ai", stopKeys: escTwice, pictures: .bare),
        .init(
            id: "crush", name: "Crush", command: "crush", resumeArgs: ["--continue"], resumeIdFlag: "--session",
            // Upgrade through Homebrew or npm, whichever installed it: `brew upgrade` alone fails on an npm install.
            install: "brew install charmbracelet/tap/crush",
            update:
                "if brew list crush >/dev/null 2>&1; then brew upgrade crush; "
                + "else npm install -g @charmland/crush@latest; fi",
            npm: "@charmland/crush",
            about: "Charm’s open source agent, any model", site: "charm.land", stopKeys: escTwice,
            pictures: .bare),
        .init(
            id: "droid", name: "Droid", command: "droid", hooks: .settingsFlag("--settings"),
            resumeArgs: ["--resume", "--last"], resumeIdFlag: "--resume",
            install: "curl -fsSL https://app.factory.ai/cli | sh", update: "droid update", npm: "droid",
            about: "Factory’s agent", apps: ["Factory"],
            site: "factory.ai"),
        // Limit: Hermes' updates aren't offered. Its releases are numbered ahead of its main branch, so an agent that
        // `hermes update` brought up to date could still read as older than the newest one.
        .init(
            id: "hermes", name: "Hermes", command: "hermes", modelFlag: "--model", resumeArgs: ["--continue"],
            resumeIdFlag: "--resume",
            install: "curl -fsSL https://hermes-agent.nousresearch.com/install.sh | bash", update: "hermes update",
            about: "Nous Research’s self-improving agent", color: "#408CD9", site: "hermes-agent.nousresearch.com",
            stopKeys: ctrlC, pictures: .named),
        .init(
            id: "copilot", name: "GitHub Copilot", command: "copilot", modelFlag: "--model", resumeArgs: ["--continue"],
            resumeIdFlag: "--resume",
            install: "npm install -g @github/copilot", update: "copilot update",
            npm: "@github/copilot", about: "GitHub Copilot in the terminal", site: "github.com",
            stopKeys: ctrlC, pictures: .named),
        .init(
            // "Run shell command? (Y)es/(N)o/(D)on't ask again [Yes]: "
            id: "aider", name: "Aider", command: "aider", waitingPatterns: defaultWaiting + [#"\(Y\)es/\(N\)o"#],
            modelFlag: "--model",
            install: "curl -LsSf https://aider.chat/install.sh | sh",
            about: "Pair programming in git, any model", site: "aider.chat", stopKeys: ctrlC),
        // CONFIGURE=false keeps provider questions out of the installer's tab. Goose asks them on its first run.
        .init(
            id: "goose", name: "Goose", command: "goose", modelFlag: "--model",
            install:
                "curl -fsSL https://github.com/aaif-goose/goose/releases/download/stable/download_cli.sh | CONFIGURE=false bash",
            update: "goose update", newestAt: "https://api.github.com/repos/aaif-goose/goose/releases/latest",
            about: "Open source, extensible agent, any model", stopKeys: ctrlC),
        .init(
            id: "auggie", name: "Augment", command: "auggie", modelFlag: "--model",
            install: "npm install -g @augmentcode/auggie", update: "npm install -g @augmentcode/auggie@latest",
            npm: "@augmentcode/auggie", about: "Augment Code’s agent", site: "augmentcode.com"),
        .init(
            id: "kiro", name: "Kiro", command: "kiro-cli", modelFlag: "--model",
            install: "curl -fsSL https://cli.kiro.dev/install | bash", update: "kiro-cli update",
            about: "AWS’s agent in the terminal", apps: ["Kiro"], site: "kiro.dev")
    ]
}
