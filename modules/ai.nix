# modules/ai.nix — aichat (quick chat) + tmux on a host.
#
# pi is deliberately NOT installed by nix. It is a single user-managed
# install (`~/.local/bin/pi` -> @earendil-works/pi-coding-agent, updated
# with `pi update self`) with all of its state in `~/.pi/agent`
# (models.json, auth.json, settings.json, agents/, extensions/). Because
# nix ships no pi binary, there is exactly ONE `pi` on PATH — no nixpkgs
# copy shadowing it, no version skew, no `pip` profile wrapper.
#
# Providers for pi: open-design and lithosai, both keyed inline in
# ~/.pi/agent/models.json (pi reads that file, not the environment, so a
# plain `pi` works with no wrapper). zai is intentionally absent.
#
# /etc/nix/ai-env (root:wheel 0640) holds the aichat provider key and is
# also sourced by t3server. Rotate freely — nothing declarative references
# the value.
{ pkgs, ... }:
let
  aiEnv = "/etc/nix/ai-env";
in
{
  environment.systemPackages = with pkgs; [
    aichat            # quick chat: `aichat 'q'` → lithosai
    tmux              # long pi sessions: ssh in, tmux attach, close the laptop
  ];

  home-manager.users.wyli = {
    programs.aichat = {
      enable = true;
      settings = {
        model = "lithosai:deepseek-ai/DeepSeek-V4.1-Flash";
        save_session = true;
        clients = [
          {
            type = "openai-compatible";
            name = "lithosai";           # the DeepSeek-V4.1-Flash provider in use
            api_base = "https://api.lithosai.cloud/v1";
            models = [
              { name = "deepseek-ai/DeepSeek-V4.1-Flash"; }
              { name = "deepseek-ai/DeepSeek-V4.1-Flash-fast"; }
            ];
          }
        ];
      };
    };
    home.sessionVariables.AICHAT_ENV_FILE = aiEnv;
  };
}
