# Hetzner

Hetzner offers ready language models through its Inference API, much like Venice. The models run in Hetzner's data centres in the EU, and prompts and answers are not stored. You pay per token, in euros. For the agent nothing changes: same address, same key, and the model is called what you name it in ModLight.

## The models

Hetzner offers these models (as of December 2026):

- **GLM 5.3:** the large model for coding agents, with tool calls, reasoning and 1 million tokens of context.
- **GLM 5.3 Flash:** smaller, faster and much cheaper, and it reads images too.
- **Qwen4 35B:** small and very cheap, reads images too.
- **Bienenelfe 1** and **Kolibri 1** by Aleph Alpha: chat models made for German and English.
- **BGE M3:** an embedding model, for example to search your own documents.

When you add a model, its prices are shown beside it, per 1 million tokens in and out, as Hetzner sets them. Input Hetzner reads from its cache costs about a quarter. Hetzner caches every request by itself; unlike with Venice, ModLight has nothing to send for it.

Hetzner does not give its prices through its API. ModLight therefore reads them as a list from modlight.ai, new models included, without an update of the app. Models you have already set up get the current prices once a day. Nothing about you is sent to modlight.ai for this. If the list cannot be reached, ModLight goes on with the last one.

## Creating a token

- Sign in to the Hetzner Console, or create an account there, and choose a project.
- Open Inference in the project and create an inference token.
- You can set a monthly limit in euros for the token. Hetzner then refuses anything beyond it, whatever ModLight does.
- Copy the token. Hetzner shows it only this once.

## Entering the token in ModLight

Enter the token under Devices → This Mac → Hetzner, or during setup with "Set Up Hetzner". ModLight checks it right away by asking Hetzner for its models. The token is kept in this Mac's keychain and only ever sent to Hetzner.

![The Hetzner token step](screenshots/en/setup-hetzner.png)

## Monthly limit and use

Hetzner reports no balance. So that ModLight can still show what is left, enter the same monthly limit under Devices → This Mac → Hetzner that you set for the token in the Hetzner Console. ModLight counts each request at Hetzner's prices and shows what was used this month and what is left, there and under "Costs". From 80 % it turns orange, at the limit red.

If you also use the same token outside ModLight, that use is missing from ModLight's count. The Hetzner Console is authoritative.

![Hetzner under Devices → This Mac](screenshots/en/settings-hetzner.png)

## Adding a Hetzner model

- Click "Add Model…" and choose "Hetzner · per token" at the top of the window.
- ModLight asks Hetzner for the current models each time you open the list, and again with "Refresh". For a model so new that its price is not in the list yet, enter the price from Hetzner's price page. Once the list has it, the price from the list applies.
- Filters narrow the list by capability: tools, code, reasoning, images, embeddings. Coding agents need tool calls.
- Give it a name. Your agent asks for the model by this name.

The model needs no start. It costs nothing until an agent uses it.

![The Hetzner catalog](screenshots/en/add-hetzner.png)

## Costs in euros

Hetzner bills in euros, RunPod and Venice in US dollars. ModLight books each request into the shared spending limits at the European Central Bank's daily rate and keeps the exact sum in euros beside it for the token's monthly limit. Choose the currency ModLight shows amounts in under "Settings".

## When Hetzner refuses

- **Invalid token or unknown model (error 401):** Hetzner also answers 401 when the model name is wrong. Model names are case-sensitive. Check the token under Devices → This Mac → Hetzner, or create a new one in the Console.
- **Monthly limit reached:** the token's limit in the Hetzner Console is used up. Raise it there, or wait for the next month.
- **Too many requests:** Hetzner allows 100 requests a minute per model. ModLight passes the refusal on to the agent as error 429; most agents then wait a moment and try again.
