# Hetzner

Hetzner bietet über seine Inference API fertige Sprachmodelle an, ähnlich wie Venice. Die Modelle laufen in Hetzners Rechenzentren in der EU, Anfragen und Antworten werden nicht gespeichert. Abgerechnet wird pro Token in Euro. Für den Agenten ändert sich nichts: gleiche Adresse, gleicher Schlüssel, und das Modell heißt so, wie du es in ModLight nennst.

## Die Modelle

Hetzner bietet diese Modelle an (Stand Dezember 2026):

- **GLM 5.3:** das große Modell für Coding-Agenten, mit Werkzeugaufrufen, Reasoning und 1 Million Token Kontext.
- **GLM 5.3 Flash:** kleiner, schneller und deutlich günstiger, versteht auch Bilder.
- **Qwen4 35B:** klein und sehr günstig, versteht auch Bilder.
- **Bienenelfe 1** und **Kolibri 1** von Aleph Alpha: Chat-Modelle für Deutsch und Englisch.
- **BGE M3:** ein Embedding-Modell, etwa für die Suche in eigenen Dokumenten.

Die Preise stehen beim Hinzufügen neben jedem Modell, pro 1 Million Token Eingabe und Ausgabe, so wie Hetzner sie festlegt. Was Hetzner aus dem Cache liest, kostet etwa ein Viertel. Hetzner cacht jede Anfrage von selbst; anders als bei Venice muss ModLight dafür nichts mitschicken.

Hetzner nennt die Preise nicht über seine Schnittstelle. ModLight holt sie deshalb als Liste von modlight.ai, auch für neue Modelle, ohne dass du die App aktualisieren musst. Modelle, die du schon eingerichtet hast, bekommen einmal am Tag die aktuellen Preise. Bei diesem Abruf geht nichts über dich an modlight.ai. Ist die Liste nicht erreichbar, rechnet ModLight mit der letzten weiter.

## Einen Token anlegen

- Melde dich in der Hetzner Console an, oder lege dort ein Konto an, und wähle ein Projekt.
- Öffne im Projekt den Bereich Inference und erstelle einen Inference-Token.
- Für den Token kannst du ein Monatslimit in Euro setzen. Hetzner lehnt dann alles ab, was darüber hinausgeht, unabhängig von ModLight.
- Kopiere den Token. Hetzner zeigt ihn nur dieses eine Mal.

## Den Token in ModLight eintragen

Trag den Token unter Geräte → Dieser Mac → Hetzner ein, oder gleich bei der Einrichtung über „Hetzner einrichten“. ModLight prüft ihn sofort, indem es Hetzner nach den verfügbaren Modellen fragt. Der Token liegt im Schlüsselbund dieses Macs und geht nur an Hetzner.

![Der Schritt zum Hetzner-Token](screenshots/de/setup-hetzner.png)

## Monatslimit und Verbrauch

Hetzner meldet kein Guthaben. Damit ModLight trotzdem zeigt, was noch übrig ist, trägst du unter Geräte → Dieser Mac → Hetzner dasselbe Monatslimit ein, das du beim Token in der Hetzner Console gesetzt hast. ModLight zählt jede Anfrage zu Hetzners Preisen mit und zeigt dort und unter „Kosten“, was diesen Monat verbraucht und was übrig ist. Ab 80 % wird die Anzeige orange, am Limit rot.

Nutzt du denselben Token auch außerhalb von ModLight, fehlt dieser Verbrauch in ModLights Zählung. Maßgeblich ist, was die Hetzner Console zeigt.

![Hetzner unter Geräte → Dieser Mac](screenshots/de/settings-hetzner.png)

## Ein Hetzner-Modell hinzufügen

- Klicke auf „Modell hinzufügen …“ und wähle oben im Fenster „Hetzner · pro Token“.
- ModLight fragt Hetzner bei jedem Öffnen der Liste nach den aktuellen Modellen, und noch einmal über „Aktualisieren“. Ist ein Modell so neu, dass sein Preis noch nicht in der Liste steht, trägst du ihn von Hetzners Preisseite ein. Sobald die Liste ihn kennt, gilt der Preis aus der Liste.
- Filter grenzen die Liste nach Fähigkeiten ein: Werkzeuge, Code, Reasoning, Bilder, Embeddings. Für Coding-Agenten brauchst du Werkzeugaufrufe.
- Vergib einen Namen. Unter diesem Namen fragt dein Agent das Modell an.

Starten musst du das Modell nicht. Es kostet nichts, bis ein Agent es nutzt.

![Der Hetzner-Katalog](screenshots/de/add-hetzner.png)

## Kosten in Euro

Hetzner rechnet in Euro ab, RunPod und Venice in US-Dollar. ModLight bucht jede Anfrage zum Tageskurs der Europäischen Zentralbank in die gemeinsamen Ausgabenlimits und führt daneben die genaue Summe in Euro für das Monatslimit des Tokens. In welcher Währung ModLight Beträge zeigt, wählst du unter „Einstellungen“.

## Wenn Hetzner ablehnt

- **Token ungültig oder Modell unbekannt (Fehler 401):** Hetzner antwortet mit 401 auch dann, wenn der Modellname nicht stimmt. Modellnamen unterscheiden Groß- und Kleinschreibung. Prüfe den Token unter Geräte → Dieser Mac → Hetzner oder lege in der Console einen neuen an.
- **Monatslimit erreicht:** Das Limit des Tokens in der Hetzner Console ist ausgeschöpft. Hebe es dort an oder warte bis zum nächsten Monat.
- **Zu viele Anfragen:** Hetzner erlaubt 100 Anfragen pro Minute und Modell. ModLight gibt die Ablehnung als Fehler 429 an den Agenten weiter; die meisten Agenten warten dann kurz und versuchen es noch einmal.
