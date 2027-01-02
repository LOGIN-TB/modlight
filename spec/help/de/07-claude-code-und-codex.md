# Claude Code und Codex

Claude Code von Anthropic und Codex von OpenAI laufen im Terminal. Beide lassen sich mit einem Modell in ModLight verwenden. ModLight reicht dafür die Schnittstellen durch, die sie brauchen: die Anthropic-Messages-API für Claude Code und die Responses-API für Codex. vLLM und llama.cpp beherrschen beide.

## Vorher

- Das Modell braucht Werkzeugaufrufe, sonst kann der Agent keine Dateien bearbeiten und keine Befehle ausführen. ModLight zeigt das bei der Prüfung.
- Beide Agenten schicken lange Anweisungen mit. Stell mindestens 128.000 Token Kontext ein, besser 200.000. Ist es weniger, warnt ModLight über dem fertigen Text.
- Starte das Modell vorher in ModLight. Ein neuer Pod braucht länger, als die Agenten warten.

## Modelle von Venice

Auch ein Venice-Modell funktioniert mit beiden Agenten, ohne Pod und ohne Wartezeit. Für Claude Code übersetzt ModLight zwischen der Anthropic-Schnittstelle und der von Venice. Wähle beim Hinzufügen ein Modell mit Werkzeugaufrufen und genug Kontext. Mehr dazu unter „Venice“.

## Claude Code

Installieren im Terminal:

```
curl -fsSL https://claude.ai/install.sh | bash
```

Wähle unter „Agenten“ „Claude Code“. Dort steht ein fertiger Befehl mit deiner Adresse, deinem Schlüssel und dem Modellnamen. Er startet Claude Code einmalig mit ModLight. In einem eigenen Kasten darunter steht dieselbe Einstellung als Funktion `claude-modlight` für die Datei `~/.zshrc`. Danach öffnest du ein neues Terminal und startest mit `claude-modlight`. Der normale Befehl `claude` behält deine übliche Anmeldung. Jeder Kasten hat einen eigenen Knopf „Kopieren“, der genau diesen Teil kopiert.

Mit `/model` siehst du in Claude Code alle passenden Modelle. Drück dort die Taste S, dann gilt die Wahl nur für diese Sitzung. Die Eingabetaste würde das Modell auch zum Standard deines normalen `claude` machen. Ist das schon passiert, wähle dort mit `/model` wieder „Default“. Modelle mit weniger als 128.000 Token Kontext oder ohne Werkzeugaufrufe lässt ModLight weg. Claude Code kennt nur eine Kontextgröße für alle Modelle; ModLight setzt die des kleinsten ein.

Gut zu wissen: Anthropic unterstützt andere Modelle in Claude Code nicht offiziell. Es funktioniert über die Anthropic-kompatible Schnittstelle, die Websuche und einige neuere Funktionen gehen aber nicht.

## Codex

Installieren im Terminal (braucht Node.js):

```
npm install -g @openai/codex
```

Wähle unter „Agenten“ „Codex“. Dort stehen zwei Teile, jeder in einem eigenen Kasten zum Kopieren: der Inhalt für die neue Datei `~/.codex/modlight.config.toml` und eine Funktion `codex-modlight` für `~/.zshrc`. „Ordner im Finder öffnen“ zeigt den Ordner `.codex`. Danach startest du mit `codex-modlight`. Der normale Befehl `codex` bleibt, wie er war.

Mit `/model` wechselst du zwischen allen Modellen, die dein Schlüssel nutzen darf. Liegen sie auf einem Server, braucht er dafür die Version 0.20 oder neuer.

Hast du Codex schon mit einer älteren ModLight-Version eingerichtet, funktioniert das weiter, aber nur mit dem einen Modell. Für die Auswahl kopiere beide Teile neu und entferne den alten Abschnitt `[model_providers.modlight]` aus `config.toml`.

Die Texte enthalten deinen ModLight-Schlüssel. Leg sie in deinen Benutzerordner, nie in ein Projekt-Repository.
