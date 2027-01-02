# Agent verbinden

ModLight stellt eine OpenAI-kompatible Adresse bereit. Jeder Coding-Agent, der einen eigenen oder OpenAI-kompatiblen Anbieter erlaubt, kann sie nutzen: OpenCode, Hermes, OpenClaw, Cline, Aider, pi, n8n und andere.

## Drei Schritte

Öffne links „Agenten“ oder klick auf der Seite eines Modells auf „Agent verbinden …“.

1. **Agent wählen:** OpenCode, pi, Claude Code, Codex, Hermes, OpenClaw oder „Anderer Agent“.
2. **Modell wählen.** Läuft der Agent nicht auf diesem Mac, gib auch an, wo: auf einem anderen Rechner in deinem Netz oder irgendwo über ModLight Cloud.
3. **Fertigen Text kopieren.** Adresse, Schlüssel und Modellname stehen schon darin, und ModLight sagt, in welche Datei er gehört. Der Schlüssel bleibt verdeckt, bis du auf „Einblenden“ klickst; „Kopieren“ nimmt immer den echten.

![Die Seite „Agenten“](screenshots/de/connection.png)

„Verbindung testen“ zeigt, ob ModLight antwortet.

- **OpenCode:** `~/.config/opencode/opencode.json`. Das Modell heißt dort `modlight/<Name>` und wird mit `/models` gewählt.
- **pi:** `~/.pi/agent/models.json`. Das Modell wird mit `/model` gewählt.
- **Claude Code** und **Codex:** ein Befehl oder eine Funktion für das Terminal, siehe „Claude Code und Codex“.
- **Hermes** und **OpenClaw:** zwei Befehle für das Terminal, siehe unten.

Steht in der Datei schon etwas, übernimm nur den Eintrag unter `providers`. Der Text enthält deinen ModLight-Schlüssel. Er gehört deshalb in deinen Benutzerordner und nie in ein Projekt-Repository.

## Anderer Agent

„Anderer Agent“ zeigt die drei Werte, die jeder Agent braucht, jeweils mit „Kopieren“. Wähle im Agenten einen eigenen oder OpenAI-kompatiblen Anbieter und trag sie ein:

- **Adresse:** auf diesem Mac `http://127.0.0.1:7635/v1`.
- **Schlüssel:** dein ModLight-Schlüssel. Ohne ihn lehnt ModLight jede Anfrage ab.
- **Modell:** der Name, den du beim Anlegen vergeben hast.

„Als Umgebungsvariablen“ zeigt dasselbe als `OPENAI_BASE_URL` und `OPENAI_API_KEY`, etwa für Aider.

## Schlüssel

Unten auf der Seite „Agenten“ stehen die Schlüssel: einer für diesen Mac und für jeden ModLight-Server so viele, wie du anlegst. „Neu erstellen …“ ersetzt den Schlüssel dieses Macs; der alte gilt sofort nicht mehr.

Liegt das Modell auf einem Server, meldet sich der Agent mit einem Schlüssel dieses Servers an. Welchen er benutzt, wählst du in Schritt 3, bei einem Server „Office“ unter „Schlüssel für Office“. Dort steht der Name des Schlüssels, nicht das Gerät, über das Anfragen laufen. Gibt es noch keinen, legt „Schlüssel erstellen“ einen an, benennt ihn nach dem Agenten, etwa „Claude Code“, und setzt ihn gleich in den Text ein. Bei „Anderer Agent“ gibst du den Namen selbst ein.

Schlüssel, die du hier erstellst, merkt sich ModLight im Schlüsselbund dieses Macs und kann sie deshalb später wieder anzeigen. Der Server selbst speichert nur einen Fingerabdruck. Einen älteren Schlüssel oder einen von einem anderen Mac trägst du einmal mit „Schlüssel eingeben …“ ein. ModLight prüft ihn beim Server und merkt ihn sich dann. Weißt du ihn nicht mehr, erstelle einen neuen. Widerrufst du einen Schlüssel, verschwindet er auch aus dem Schlüsselbund.

## Zwischen Modellen wechseln

Der fertige Text übergibt nicht nur das gewählte Modell, sondern alle, die der Schlüssel nutzen darf. Im Agenten wechselst du dann mit `/model`, bei OpenCode mit `/models`. Schritt 2 zeigt unter „Im Agenten ebenfalls verfügbar“, welche das sind.

- **Hermes** und **Codex** fragen ModLight selbst nach den Modellen. Ein Modell, das du später hinzufügst, erscheint von allein. Codex braucht dafür auf einem Server die Version 0.20 oder neuer.
- Bei **OpenCode, pi, Claude Code** und **OpenClaw** steht die Liste im Text. Nach einem neuen Modell kopierst du ihn neu.

Wählst du ein gestopptes Modell auf einer eigenen Grafikkarte, startet ModLight es mit der ersten Anfrage. Ab dann kostet es Geld.

Soll ein Agent nur bestimmte Modelle sehen, erstelle für ihn einen Schlüssel, der auf diese Modelle begrenzt ist. Das geht bei Modellen auf einem Server.

## Hermes

Wähle „Hermes“ und kopiere den ersten Kasten in ein Terminal auf dem Rechner, auf dem Hermes läuft. Er trägt ModLight als Anbieter ein; den Schlüssel legt Hermes in seiner Datei `.env` ab. Der zweite Kasten macht das gewählte Modell zum Standard. Starte danach einen neuen Chat. Hermes braucht mindestens 64.000 Token Kontext.

## OpenClaw

Wähle „OpenClaw“ und kopiere den ersten Kasten in ein Terminal auf dem Rechner, auf dem OpenClaw läuft. Er trägt ModLight in `~/.openclaw/openclaw.json` ein und lässt alles andere stehen. Der zweite Kasten macht das gewählte Modell zum Standard.

## Was bei der ersten Anfrage passiert

Läuft das Modell gerade nicht, startet ModLight es von selbst und hält die Anfrage fest, bis es antwortet. Ein gestoppter Pod mit zwischengespeichertem Modell ist nach etwa einer Minute wieder da. Ein ganz neuer Pod braucht bis zu 25 Minuten. Starte ein neues Modell deshalb beim ersten Mal in ModLight selbst.

Ein so geweckter Pod hat kein festes Ende. Er stoppt, wenn keine Anfragen mehr kommen (Leerlauf-Stopp), spätestens nach der Höchstlaufzeit von 12 Stunden.
