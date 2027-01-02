# Erste Schritte

ModLight gibt deinem Coding-Agenten auf diesem Mac, zum Beispiel OpenCode, eine Adresse und einen Schlüssel für offene Sprachmodelle, egal wo sie laufen: auf einer gemieteten Grafikkarte bei RunPod, die ModLight startet und wieder stoppt, oder als fertiges Modell bei Venice oder Hetzner, abgerechnet pro Token. Der Agent spricht mit jedem Modell wie mit einem OpenAI-Dienst; ModLight leitet die Anfrage weiter und behält die Kosten im Blick.

Diese Seite beginnt mit RunPod. Für Venice und Hetzner gibt es eigene Seiten.

## So findest du dich zurecht

Links stehen fünf Einträge. Sie bleiben gleich, egal wie viele Modelle und Server du hast:

- **Übersicht:** was läuft, was es kostet und was deine Aufmerksamkeit braucht.
- **Modelle:** alle deine Modelle. Hier steht auch „Modell hinzufügen …“.
- **Agenten:** verbindet OpenCode, Claude Code und andere in drei Schritten und zeigt die Schlüssel.
- **Kosten:** was du ausgegeben hast, und deine Ausgabenlimits.
- **Geräte:** dieser Mac und jeder ModLight-Server, jeweils mit Erreichbarkeit, Anbietern und Regeln.

Was zu einem Gerät gehört, steht unter „Geräte“. Was die App selbst betrifft, etwa Währung und Updates, steht unten unter „Einstellungen“.

Am Anfang zeigt die Übersicht drei Schritte: Anbieter verbinden, Modell hinzufügen, Agent verbinden. Sind alle drei erledigt, verschwindet die Liste.

![Die Übersicht](screenshots/de/overview.png)

## Was du brauchst

- Ein Konto bei RunPod mit etwas Guthaben. Abgerechnet wird pro Minute, solange ein Pod läuft.
- Einen RunPod-Schlüssel (dort „API Key“). ModLight führt dich beim ersten Start dorthin.
- Optional ein Hugging-Face-Token, nur für gesperrte Modelle wie Llama oder Gemma.

## Den RunPod-Schlüssel anlegen

- Öffne in ModLight die Einrichtung (Hilfe → Einrichtung erneut ausführen) und klicke auf „RunPod-Einstellungen öffnen“.
- Melde dich an. Unter „API Keys“ klickst du auf „Create API Key“ und nennst ihn „ModLight“.
- Wähle die Berechtigung „All“ oder „Restricted“ mit Lese- und Schreibrecht für Pods.
- Kopiere den Schlüssel und füge ihn in ModLight ein. RunPod zeigt ihn nur dieses eine Mal.
- „Prüfen und speichern“ testet den Schlüssel sofort. ModLight legt ihn im Schlüsselbund dieses Macs ab und schickt ihn nur an RunPod.

![Der Schritt zum Schlüssel in ModLight](screenshots/de/setup-key.png)

## Hugging-Face-Token (empfohlen)

Die Einrichtung bietet als zweiten Schritt einen Hugging-Face-Token an. Er ist freiwillig, aber empfohlen: Pods laden Modelle über Adressen, die RunPod mit anderen Kunden teilt, und Hugging Face begrenzt Downloads ohne Konto stärker. Für gesperrte Modelle wie Llama oder Gemma ist er Pflicht. Ein Token mit Leserecht genügt.

## Das erste Modell

- Klicke unter „Modelle“ auf „Modell hinzufügen“.
- Suche nach einem Namen oder füge einen Link von huggingface.co ein.
- ModLight prüft Format, Größe und ob das Modell Werkzeugaufrufe kann, die Coding-Agenten brauchen. Gibt es eine kleinere 4-Bit-Variante, schlägt ModLight sie vor.
- Lege fest, wo der Pod laufen darf (überall, nur EU, EU und EWR, auf Wunsch nur Secure Cloud). Vorbelegt ist, was du unter „Geräte“ für diesen Mac eingestellt hast; die Wahl gilt nur für dieses Modell.
- Wähle den Kontext und was dir wichtig ist: sparsam, ausgewogen oder schnell. ModLight zeigt, wie viel Kartenspeicher das Modell dafür braucht, und passende Karten mit Preis pro Stunde, geschätztem Tempo und Standort. Änderst du den Kontext, passt sich die Liste an.
- Vergib einen Namen. Unter diesem Namen fragt dein Agent das Modell an.
- Entscheide, ob das Modell zwischengespeichert wird (schneller Neustart, aber Kosten im gestoppten Zustand) oder nicht (Standard).

Bis hierhin kostet nichts. „Hinzufügen und starten“ führt direkt zum Start, „Nur hinzufügen“ legt das Modell an, ohne eine Karte zu mieten.

## Starten

Den Knopf „Starten“ findest du in der Liste unter „Modelle“ und auf der Seite des Modells direkt unter seinem Status. Er fragt, wie lange der Pod laufen soll, und zeigt die Kosten bis dahin. Ein neuer Pod braucht 10 bis 25 Minuten: Der Host bei RunPod lädt zuerst die Engine (etwa 9 GB bei vLLM, 4 GB bei llama.cpp), dann das Modell. Gemessen: 22 Minuten für ein kleines Modell. Einen gestoppten Pod fortzusetzen dauert etwa eine Minute (gemessen: 64 Sekunden), weil er seine Festplatte behält.


![Starten mit „Läuft bis“](screenshots/de/start.png)

## Ohne Pod: Venice oder Hetzner

Statt eine Karte zu mieten, kannst du auch ein fertiges Modell von Venice.ai verwenden. Es antwortet sofort und kostet pro Token statt pro Stunde. Dafür brauchst du ein Konto und einen Schlüssel bei Venice. Wie das geht, steht unter „Venice“. Hetzner bietet fertige Modelle genauso an, gehostet in der EU und abgerechnet in Euro; siehe „Hetzner“.
