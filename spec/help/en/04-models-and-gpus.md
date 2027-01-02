# Models and GPUs

## Which model?

Coding agents need models that can make tool calls. ModLight reads this from the model's chat template and shows it during the check. Without it, an agent cannot read files or run commands.

4-bit builds (AWQ, GPTQ, NVFP4 or GGUF in Q4) need about half the memory of the originals. In one measurement, the same 27-billion-parameter model on the same card ran more than twice as fast in 4 bits and had twice the room for context.

## GGUF models

Many models on Hugging Face exist only as GGUF. ModLight runs them with llama.cpp and every other format with vLLM. ModLight picks the engine from the format. For some models you can choose another one, see "Strata and Basalt".

A GGUF repository usually holds the model in many quantisations, such as Q4_K_M, Q8_0 or BF16. You pick one during the check; ModLight suggests Q4_K_M, llama.cpp's own default. As a rule of thumb, 4 bits need half the memory of 8 bits and lose little. Below 4 bits (Q2, Q3) models get noticeably worse at code and tool calls. Q8_0 and BF16 are close to the original but need two to four times the memory.

ModLight reads how much memory a token needs from the GGUF file's header, without downloading the model. llama.cpp's engine is about 4 GB, much smaller than vLLM's, so a new pod is often ready sooner. MLX builds run on Apple chips only, not at RunPod.

## Strata and Basalt (experimental)

For some models ModLight offers the field "Engine" when you add them and under "Edit…". The preset is "Automatic", which means llama.cpp or vLLM. You can choose between two young engines that were much faster in our tests. Measured on 2 January 2027 with Qwen4-35B-A3B on an RTX PRO 6000, tokens per second for a single request. Basalt ran twice, on two different machines, hence two values:

| Engine | Writing code | Editing code | German text | Cards | Models |
|---|---|---|---|---|---|
| llama.cpp | 163 | 168 | 163 | almost all | all GGUF models |
| Strata | 572 | 724 | 430 | NVIDIA from the RTX generation on | Qwen4-35B-A3B as GGUF by unsloth in UD-Q4_K_XL |
| Basalt | 496 and 705 | 910 and 1,262 | 296 and 430 | RTX 50 and RTX PRO Blackwell | Qwen4-35B-A3B |

Both guess the next words ahead, so they are fastest when text repeats, as when editing code. On an A100, Strata was about two and a half times as fast as llama.cpp.

With 32,768 tokens of context, the model also fits on a single 32 GB card with either engine. On an RTX PRO 4500 Blackwell, Strata wrote 329, 501 and 254 tokens per second and Basalt 492, 854 and 307, in the order of the table.

Basalt loads its own 4-bit file of the model, whichever quantisation you picked. We did not compare the quality of the answers.

Both engines come from small projects and change quickly, so ModLight pins their version. If a model does not start with one, or answers badly, set the engine back to "Automatic". After a change, the next start downloads the model again, even if it was kept on disk.

Models on a server need ModLight server 0.19 or later.

## Economical, balanced or fast

- **Economical** puts the cheapest card the model fits on first.
- **Balanced** picks, among cards managing about 15 tokens per second or more, the best speed for the price.
- **Fast** puts the fastest card first.

The speed is an estimate from the card's memory bandwidth, and usually below what is actually reached.

## When the card is taken

Free cards are scarce at RunPod and change within seconds. You decide for each model what happens then, when you add it or under "Edit…":

- **"Wait for this card only":** ModLight tries every 30 seconds until the card is free and takes no other.
- **"Use another card, up to a price":** ModLight tries your card first, then the next suitable ones up to that price per hour. Which ones those are right now, and what they cost, is listed below. The preset is half more than your card costs.

This also holds when an agent wakes the model or a schedule starts it. The model then shows which card it got, in orange when it costs more than yours. Spending limits apply regardless.

If no allowed card is free, ModLight books nothing:

- **Started by hand:** the start window lists the cards that may be free, with their price and how much more they cost. Start on one of them, or let ModLight wait.
- **Waiting:** ModLight keeps trying until the end of the run or the schedule and then starts by itself. The model's page shows "Waiting for a Card". "Stop Waiting" ends it.
- **Woken by an agent:** ModLight waits for half an hour. The agent gets an error that says why.

Models from an older version keep the earlier rule until you edit them: a replacement may cost at most as much more as set under "Devices" at the device → RunPod → "Another card may cost more by", 50 % at first.

![The start asks before a pricier card](screenshots/en/start-price.png)

## Context

Context is how much text the model sees at once. Coding agents need a lot of it. When you add a model you choose it first, up to the model's maximum, including 256,000 or 1 million tokens. ModLight then shows only cards that hold it.

ModLight reads how much memory one token needs from the model's configuration. Small models need much less per token than large ones, so very long contexts fit on smaller cards for them. ModLight keeps a margin, so vLLM does not refuse to start after the download.

## Several cards

If a long context does not fit on one card, ModLight suggests 2, 4 or 8 cards in one pod, for example "2 × L40S". vLLM then spreads the model across all of them, which also makes it faster. llama.cpp spreads the model's layers across the cards: more room, but no extra speed for a single request. The price covers all cards together. Getting several identical cards free at once is harder at RunPod; if needed, ModLight tries the next suggestions.

## Usage

While a model runs, "Technical details" on its page shows what the pod is doing:
- **Rings** for GPU load, graphics memory in use (VRAM), CPU, memory and disks, one set per card when there are several. Memory and disks turn orange from 85 % and red from 95 %.
- **Tiles with the engine's figures:**
  - **Writing** and **Reading:** tokens per second while answering and while reading the prompt, over the latest requests. Between requests the last value stays.
  - **Prompt cache:** the share of prompt tokens taken from the cache instead of being read again. Agents such as Claude Code send the whole conversation with every request; a high share makes answers quick.
  - **Requests** (running and waiting), with vLLM the **Context cache**, **Since the start** (tokens read and written) and the **Card** with temperature and power.
- **A chart** of the last 30 minutes.

The model list, the overview and the menu bar show the GPU load beside every running model.

The pod measures this itself, about every 10 seconds, because RunPod's API does not report graphics memory in use. vLLM taking almost all graphics memory is normal: it reserves it for the context cache when it starts. GPU load and tokens per second show whether the model is working.

Pods created by an earlier ModLight version report no usage, also when they are resumed with "Keep model on disk". The figures appear once the model starts on a new pod.

## On several Macs

A model belongs to the Mac you added it on. ModLight also keeps each model in your RunPod account, out of sight and free of charge. A second Mac with the same RunPod key therefore lists all of the first Mac's models, running and stopped, under "From other Macs" on the "Models" page. It looks every minute, or at once with the arrow next to the heading.

"Start…" moves a stopped model to this Mac and then asks how long it should run. "Take Over" moves it without starting it. From then on this Mac starts, stops and bills it, and your agents connect to it.

The first Mac lets go within a minute, or the next time it runs, and shows "Managed by …". It leaves the model alone, and requests from its agents for that model are told to use the other Mac. "Take Back" moves the model back to it. Deleting a model another Mac took over removes it from this Mac only.

Both Macs need ModLight 0.7 or later. Models of a Mac with an older version appear only while they have a pod. For several computers using the same models at once, a ModLight server is the better fit.
