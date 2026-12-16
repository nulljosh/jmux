import Foundation

enum ShellIntegration {
    /// Writes a ZDOTDIR shim that loads the user's zsh config, then reports cwd (OSC 7) and titles.
    static func install(in dir: URL) -> String {
        let z = dir.appendingPathComponent("zsh")
        try? FileManager.default.createDirectory(at: z, withIntermediateDirectories: true)
        let zshenv = """
        # jmux shell integration (auto-generated)
        if [[ -n "$JMUX_USER_ZDOTDIR" ]]; then ZDOTDIR="$JMUX_USER_ZDOTDIR"; else unset ZDOTDIR; fi
        [[ -f "${ZDOTDIR:-$HOME}/.zshenv" ]] && source "${ZDOTDIR:-$HOME}/.zshenv"
        if [[ -o interactive ]]; then
          autoload -Uz add-zsh-hook
          _jmux_precmd() { printf '\\e]7;file://%s%s\\a' "${HOST}" "${PWD// /%20}"; printf '\\e]2;\\a'; printf '\\e]133;A\\a'; }
          _jmux_preexec() { printf '\\e]2;%s\\a' "${1%% *}"; }
          add-zsh-hook precmd _jmux_precmd
          add-zsh-hook preexec _jmux_preexec
        fi
        """
        try? zshenv.write(to: z.appendingPathComponent(".zshenv"), atomically: true, encoding: .utf8)
        // fish reads $XDG_DATA_DIRS/fish/vendor_conf.d/*.fish before the user's config.
        let f = dir.appendingPathComponent("shell/fish/vendor_conf.d")
        try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        let fish = """
        # jmux shell integration (auto-generated)
        status is-interactive; or exit
        function __jmux_prompt --on-event fish_prompt
            printf '\\e]7;file://%s%s\\a' $hostname (string replace -a ' ' '%20' -- $PWD)
            printf '\\e]2;\\a'
        end
        # Title is the running command and stays empty at the prompt; jmux shows the folder itself.
        function fish_title
            if set -q argv[1]; and test -n "$argv[1]"
                echo (string split -m1 ' ' -- $argv[1])[1]
            end
        end
        """
        try? fish.write(to: f.appendingPathComponent("jmux.fish"), atomically: true, encoding: .utf8)
        // bash: started with --init-file, so this stands in for login startup, then adds the hooks.
        let b = dir.appendingPathComponent("bash")
        try? FileManager.default.createDirectory(at: b, withIntermediateDirectories: true)
        let bash = """
        # jmux shell integration (auto-generated)
        [ -f /etc/profile ] && . /etc/profile
        if [ -f ~/.bash_profile ]; then . ~/.bash_profile; elif [ -f ~/.bash_login ]; then . ~/.bash_login; elif [ -f ~/.profile ]; then . ~/.profile; fi
        _jmux_precmd() { local s=$?; printf '\\e]7;file://%s%s\\a' "$HOSTNAME" "${PWD// /%20}"; printf '\\e]2;\\a'; printf '\\e]133;A\\a'; _jmux_ran=; return $s; }
        _jmux_preexec() {
          [ -n "$COMP_LINE" ] || [ -n "$_jmux_ran" ] && return
          case "$BASH_COMMAND" in _jmux_*) return ;; esac
          _jmux_ran=1; printf '\\e]2;%s\\a' "${BASH_COMMAND%% *}"
        }
        PROMPT_COMMAND="${PROMPT_COMMAND:+$PROMPT_COMMAND;}_jmux_precmd"
        trap '_jmux_preexec' DEBUG
        """
        try? bash.write(to: b.appendingPathComponent("jmux.bash"), atomically: true, encoding: .utf8)
        return z.path
    }
}
