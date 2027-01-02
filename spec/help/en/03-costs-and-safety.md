# Costs and Safety

A rented pod costs money while it runs, whether anyone uses it or not. ModLight stops it in several ways.

## Every start has an end

When you start, you choose "Runs until", two hours for example, or a time of day. ModLight shows the most it can cost. You can extend it while it runs, in the model or with "Model → Extend by One Hour".

![A running model](screenshots/en/models.png)

## Idle stop

When no request comes in for a while, the pod stops, after 30 minutes by default. It cannot be switched off, only shortened or lengthened. The one exception is a schedule with "Available throughout".

## Schedule

A start takes 10 to 25 minutes. To have a model ready in the morning, click "Set Up Schedule…" on its page and choose the days, "Ready from" and "Until". ModLight then starts it 30 minutes earlier.

- **"Available throughout" on:** the model stays on until the end, also without requests.
- **Off:** it starts in the morning and stops when idle, as usual. The next request starts it again.

![Setting up a schedule](screenshots/en/schedule.png)

Before you save, it says what that costs a week. At 1 USD an hour, Monday to Friday from 8 to 18 comes to 52.50 USD with the earlier start. Spending limits always apply. If a limit is too low for it, ModLight says so beforehand.

- If you stop the model by hand, it stays off until the next window, unless you start it or an agent asks for it.
- If no allowed card is free, ModLight keeps trying until the window ends.
- After three failed starts in one window ModLight stops trying until the next one, to keep the cost down.
- Outside these times a request starts the model as usual.

On a ModLight server this is reliable. On this Mac it works only while the Mac is awake and ModLight runs. "Keep this Mac awake during these times" stops it from falling asleep by itself. With the lid closed it still sleeps, and the safety stop ends the model.

## Safety stop inside the pod

Every pod runs a small watchdog. If it hears nothing from ModLight for 15 minutes, it stops the pod itself. That covers a sleeping Mac, a crashed ModLight or a lost network. It uses a key RunPod puts into every pod that can control only that pod. Your own RunPod key never leaves your Mac.

## Spending limits

Under "Costs", "Change Limits…" sets how much ModLight may spend per day and per month. This Mac and each server have limits of their own. At a limit, ModLight stops the pods and does not start them again until the next day or month, not even when an agent asks.

Models at Venice and Hetzner count too: ModLight adds their per-token costs to the same limits and sends them no more requests once a limit is reached. More under "Venice" and "Hetzner".

## Euros or dollars

RunPod and Venice bill in US dollars, Hetzner in euros. Under "Settings" you choose the currency ModLight shows amounts and keeps the limits in. It converts at the reference rate the European Central Bank publishes every working day, read once a day; nothing about you goes to the ECB. Switching the currency converts the limits too, rounded to whole amounts. A model's prices stay as the provider sets them, so Hetzner's are in euros.

![The Costs view](screenshots/en/costs.png)

"Costs" opens with tiles for what is spent today and this month, what is billed per hour right now, how long your RunPod and Venice credit lasts, and for Hetzner what is left of the monthly limit you entered. The limits and the chart of the last 30 days are split into your own GPU at RunPod (green), Venice (blue) and Hetzner (purple). Below are the ready models by this month's cost and the models on your own GPU with what they cost while running. With a ModLight server, "Costs" adds up all devices; the picker at the top shows one only.

The figures are ModLight's own count: price per hour times running time for pods, each answer's cost for Venice and Hetzner. The providers' billing is authoritative. RunPod credit covers the whole account, other pods included; under a day of runway its tile turns orange.

The refresh button in the toolbar (⌘R) asks RunPod and every server at once. A pod you deleted in RunPod's console disappears from ModLight within seconds anyway.

## Quitting ModLight

With pods still running, ModLight asks before quitting. "Stop and Quit" is the default. If you keep them running, your agent can no longer reach them, and the safety stop ends them after the set time.

Closing the window does not quit ModLight. It keeps running in the menu bar, and your agent stays connected.

## Keep model on disk

For each model you decide whether it stays on a disk at RunPod between runs:

- **Off (default):** at the end of a run ModLight deletes the pod. Nothing is billed until the next start. Each start downloads the model again, which takes 10 to 25 minutes.
- **On:** the pod is only stopped and keeps its disk. The next start takes about a minute. RunPod charges 0.20 USD per GB and month for the disk while the pod is stopped, 0.10 USD while it runs. It is billed by the hour: for 30 GB that is about 0.008 USD an hour while stopped, or 6 USD a month.

ModLight shows these costs per hour and per month when you add a model, when you start it and on the model's page. "Costs" lists every model with what it costs right now: the GPU and storage while it runs, the kept disk while it is stopped, otherwise nothing. ModLight counts these costs towards your spending limits. Pods with a disk left unused for longer than the set period (Devices → This Mac → RunPod, 3 days by default) are deleted, disk included, never earlier. If the card on the pod's machine is taken when it resumes, the pod and its disk are kept. ModLight then tries again every 30 seconds until the end you chose when you started it, and resumes the pod as soon as the card is free. If the model may use another card (see "Models and GPUs"), ModLight downloads it again on a free card instead. Meanwhile the model shows "Waiting for a card". "Stop Waiting" cancels this. "Start on a New Card…" builds a new pod and downloads the model again. The old pod and its disk stay until the new one answers; if the new one fails, the old one is kept. Change the switch under "Edit" while the model is stopped.
