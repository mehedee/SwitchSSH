#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h:h}"
OUT="$ROOT/.build/verification/persistence-harness"
mkdir -p "${OUT:h}"

swiftc \
  -parse-as-library \
  "$ROOT/Sources/SwitchSSH/Models.swift" \
  "$ROOT/Sources/SwitchSSH/PremiumServices.swift" \
  "$ROOT/Sources/SwitchSSH/AppStorage.swift" \
  "$ROOT/Sources/SwitchSSH/ProcessRunner.swift" \
  "$ROOT/Sources/SwitchSSH/ProfileService.swift" \
  "$ROOT/Sources/SwitchSSH/RepositoryService.swift" \
  "$ROOT/Sources/SwitchSSH/HostManagementService.swift" \
  "$ROOT/Sources/SwitchSSH/ImportService.swift" \
  "$ROOT/Sources/SwitchSSH/GitIntelligenceServices.swift" \
  "$ROOT/Sources/SwitchSSH/KeyGenerationService.swift" \
  "$ROOT/Sources/SwitchSSH/SSHKeyManagementService.swift" \
  "$ROOT/Tests/PersistenceHarness/main.swift" \
  -o "$OUT"
"$OUT"

for icon in TerminalKey SshTunnel AgentOrbit RepositoryBridge CoffeeTerminal PhpTerminal NodeTerminal ReactTerminal PythonTerminal GoTerminal; do
  test -f "$ROOT/Sources/SwitchSSH/Resources/Icons/Icon${icon}.png"
  sips -g hasAlpha "$ROOT/Sources/SwitchSSH/Resources/Icons/Icon${icon}.png" | grep -q "yes"
done

echo "Professional UI asset checks passed"
