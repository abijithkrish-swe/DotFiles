# 78) agent-browser
# Versions come from the components manifest: the native binary from
# github.com/vercel-labs/agent-browser/releases in
# ~/Components/AgentBrowser/<version>/bin/agent-browser. It drives Chrome for
# Testing, which `agent-browser install` downloads once.
agent_browser_list() { components_list agent-browser AgentBrowser; }

use_agent_browser() {
  if [[ "$1" == "off" ]]; then agent_browser_clear; return; fi
  components_activate agent-browser AgentBrowser _AGENT_BROWSER_ACTIVE_BIN "$1" || return 1
  echo "Switched to agent-browser $CM_V"; agent-browser --version
  return 0   # activation decides the result, not the version check (toolup counts failures)
}

agent_browser_clear() { components_deactivate agent-browser AgentBrowser _AGENT_BROWSER_ACTIVE_BIN; echo "agent-browser removed"; }
alias agent_browser_use='use_agent_browser'
alias agent_browser_off='agent_browser_clear'

load_components_completion "use_agent_browser" "agent-browser"
