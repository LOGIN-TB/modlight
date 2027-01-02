# Kosten und Sicherheit

Ein gemieteter Pod kostet Geld, solange er läuft, auch wenn niemand ihn benutzt. ModLight stoppt ihn deshalb auf mehreren Wegen.

## Jeder Start hat ein Ende

Beim Starten wählst du „Läuft bis“, etwa zwei Stunden oder eine Uhrzeit. ModLight zeigt, was das höchstens kostet. Solange er läuft, kannst du verlängern, im Modell oder im Menü „Modell → Um eine Stunde verlängern“.

![Ein laufendes Modell](screenshots/de/models.png)

## Leerlauf-Stopp

Kommt eine Weile keine Anfrage, stoppt der Pod, standardmäßig nach 30 Minuten. Abschalten lässt sich das nicht, nur die Dauer ändern. Die einzige Ausnahme ist ein Zeitplan mit „Durchgehend verfügbar“.

## Zeitplan

Ein Start dauert 10 bis 25 Minuten. Soll ein Modell morgens schon bereit sein, klick auf seiner Seite auf „Zeitplan einrichten …“ und wähle Tage, „Bereit ab“ und „Bis“. ModLight startet dann 30 Minuten früher.

- **„Durchgehend verfügbar“ an:** Das Modell bleibt bis zum Ende an, auch ohne Anfragen.
- **Aus:** Es startet morgens und stoppt bei Leerlauf wie sonst. Die nächste Anfrage startet es wieder.

![Einen Zeitplan einrichten](screenshots/de/schedule.png)

Bevor du sicherst, steht da, was das pro Woche kostet. Bei 1 USD pro Stunde sind es für Montag bis Freitag von 8 bis 18 Uhr mit dem früheren Start 52,50 USD. Die Ausgabenlimits gelten immer. Reicht ein Limit nicht, sagt ModLight das vorher.

- Stoppst du das Modell von Hand, bleibt es bis zum nächsten Zeitfenster aus, außer du startest es oder ein Agent fragt es an.
- Ist keine erlaubte Karte frei, versucht ModLight es bis zum Ende des Zeitfensters weiter.
- Scheitern drei Starts in einem Zeitfenster, hört ModLight bis zum nächsten auf, damit keine Kosten auflaufen.
- Außerhalb der Zeiten startet eine Anfrage das Modell wie gewohnt.

Auf einem ModLight-Server klappt das zuverlässig. Auf diesem Mac nur, solange er wach ist und ModLight läuft. „Diesen Mac in dieser Zeit wach halten“ verhindert, dass er von selbst einschläft. Klappst du ihn zu, schläft er trotzdem, und die Notbremse stoppt das Modell.

## Notbremse im Pod

In jedem Pod läuft ein kleiner Wächter. Hört er 15 Minuten nichts von ModLight, stoppt er den Pod selbst. Das greift, wenn dein Mac schläft, ModLight abstürzt oder das Netz weg ist. Er benutzt dafür einen Schlüssel, den RunPod in jeden Pod legt und der nur diesen einen Pod steuern kann. Dein eigener RunPod-Schlüssel verlässt den Mac nie.

## Ausgabenlimits

Unter „Kosten“ legst du mit „Limits ändern …“ fest, wie viel ModLight pro Tag und pro Monat ausgeben darf. Dieser Mac und jeder Server haben eigene Limits. Ist ein Limit erreicht, stoppt ModLight die Pods und startet sie bis zum nächsten Tag oder Monat nicht wieder, auch nicht auf Anfrage eines Agenten.

Modelle bei Venice und Hetzner zählen mit: ModLight rechnet ihre Kosten pro Token in dieselben Limits ein und schickt am Limit keine Anfragen mehr an sie. Mehr dazu unter „Venice“ und „Hetzner“.

## Euro oder Dollar

RunPod und Venice rechnen in US-Dollar ab, Hetzner in Euro. Unter „Einstellungen“ wählst du, in welcher Währung ModLight Beträge zeigt und die Limits führt. Umgerechnet wird zum Referenzkurs, den die Europäische Zentralbank an jedem Arbeitstag veröffentlicht; ModLight holt ihn einmal am Tag. Dabei geht nichts über dich an die EZB. Wechselst du die Währung, rechnet ModLight die Limits mit um und rundet auf ganze Beträge. Die Preise eines Modells stehen weiter so da, wie der Anbieter sie festlegt, bei Hetzner also in Euro.

![Die Ansicht „Kosten“](screenshots/de/costs.png)

„Kosten“ zeigt oben in Kacheln, was heute und diesen Monat ausgegeben ist, was im Moment pro Stunde anfällt und wie lange die Guthaben bei RunPod und Venice noch reichen; bei Hetzner, was vom eingetragenen Monatslimit übrig ist. Die Limits und das Diagramm der letzten 30 Tage sind nach eigener GPU bei RunPod (grün), Venice (blau) und Hetzner (lila) geteilt. Darunter stehen die fertigen Modelle nach Kosten im Monat und die Modelle auf eigener GPU mit ihren laufenden Kosten. Mit einem ModLight-Server zählt „Kosten“ alle Geräte zusammen; die Auswahl oben zeigt nur eines.

Die Zahlen zählt ModLight selbst: bei Pods Preis pro Stunde mal Laufzeit, bei Venice und Hetzner aus jeder Antwort. Genau abgerechnet wird bei den Anbietern. Das Guthaben bei RunPod gilt für das ganze Konto, andere Pods eingeschlossen; unter einem Tag Reichweite wird die Kachel orange.

Der Knopf zum Aktualisieren in der Symbolleiste (⌘R) fragt RunPod und alle Server sofort. Ein Pod, den du in der RunPod-Konsole gelöscht hast, verschwindet aus ModLight ohnehin binnen Sekunden.

## ModLight beenden

Laufen noch Pods, fragt ModLight vor dem Beenden nach. „Stoppen und beenden“ ist die Voreinstellung. Lässt du sie weiterlaufen, erreicht dein Agent sie nicht mehr, und die Notbremse stoppt sie nach der eingestellten Zeit.

Das Fenster zu schließen beendet ModLight nicht. Die App läuft in der Menüleiste weiter, und dein Agent bleibt verbunden.

## Modell zwischenspeichern

Pro Modell entscheidest du, ob es zwischen zwei Läufen auf einer Festplatte bei RunPod bleibt:

- **Aus (Standard):** Am Ende eines Laufs löscht ModLight den Pod. Bis zum nächsten Start kostet nichts. Dafür lädt jeder Start das Modell neu, das dauert 10 bis 25 Minuten.
- **An:** Der Pod wird nur gestoppt und behält seine Festplatte. Der nächste Start dauert etwa eine Minute. RunPod berechnet die Festplatte mit 0,20 USD pro GB und Monat, solange der Pod gestoppt ist, im Betrieb mit 0,10 USD. Abgerechnet wird stundenweise: Bei 30 GB sind das im gestoppten Zustand etwa 0,008 USD pro Stunde oder 6 USD im Monat.

ModLight zeigt diese Kosten pro Stunde und pro Monat beim Anlegen, beim Start und beim Modell. Unter „Kosten“ steht jedes Modell mit dem, was es gerade kostet: im Betrieb GPU und Speicher, gestoppt mit behaltener Festplatte deren Preis, sonst nichts. ModLight rechnet diese Kosten in die Ausgabenlimits ein. Pods mit Festplatte, die länger als die eingestellte Frist nicht benutzt wurden (Geräte → Dieser Mac → RunPod, Standard 3 Tage), löscht ModLight samt Festplatte, vorher nie. Ist beim Fortsetzen die Karte auf dem Rechner des Pods belegt, bleibt der Pod mit seiner Festplatte erhalten. ModLight versucht es dann alle 30 Sekunden erneut, bis zu dem Ende, das du beim Start gewählt hast, und setzt den Pod fort, sobald die Karte frei ist. Darf das Modell eine andere Karte nehmen (siehe „Modelle und Grafikkarten“), lädt es ModLight stattdessen auf einer freien Karte neu. Das Modell zeigt so lange „Wartet auf eine Karte“. Mit „Warten beenden“ brichst du ab. „Auf neuer Karte starten …“ baut einen neuen Pod und lädt das Modell neu. Der alte Pod und seine Festplatte bleiben, bis der neue antwortet. Scheitert der neue, bleibt der alte erhalten. Den Schalter änderst du unter „Bearbeiten“, solange das Modell gestoppt ist.
