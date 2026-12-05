---
paths:
  - "lib/llm.rb"
  - "lib/openai_client.rb"
  - "lib/anthropic_client.rb"
  - "lib/usage.rb"
  - "lib/prompt_spec.rb"
  - "prompts/*/spec.json"
  - "test/llm_test.rb"
  - "test/openai_client_test.rb"
  - "test/anthropic_client_test.rb"
  - "test/usage_test.rb"
---

# The model: `LLM`, the clients and the usage

- `LLM` (`lib/llm.rb`) is the seam between providers: the typed errors, one shared `Transport` over `Net::HTTP`, `LLM.client`, `LLM.key_var` and `LLM.report`.
- A client has two methods: `extract(pdf_path, spec) -> Hash` for a PDF, and `ask(text, spec) -> Hash` for text (Revisar's guesses). The spec is a `PromptSpec` of the app, and its other keys go to the API as they are. Keys that start with `_` never reach the API.
- Each client writes one `Usage` row per call, before it parses the answer, because the call is paid either way. `Usage::PRICES` is USD per million tokens (input, cached input, output) from the OpenAI price page, which is also micro-dollars per token. A test makes sure that each model in `prompts/` has a price. An unknown model, such as each Anthropic model today, costs 0 with a warning in the job log. The owner of the ledger pays, so the row names the owner. The row also names the upload: the directory of the PDF, `incoming/<token>/`. So a second extraction of one upload counts as a retry. A new provider is one class and one entry in `LLM::PROVIDERS`.
- `usage` has no foreign keys (`db/4_*.sql`). A row outlives its ledger and its user, so the cap still counts the calls of a deleted ledger, and the costs stay for the totals.
- `Usage.cap_micros` is the user's `monthly_cap_micros`, or 3 USD when it is NULL. The month is the calendar month in local time.
- `OpenAIClient` uses the Responses API with the PDF as `input_file`, in background mode with a 2 s poll. The classifier uses the same client.
  - OpenAI sometimes leaves a background response `queued` for good. On 2026-10-26, four of eight stayed queued for 10 to 15 minutes, and the same requests, sent again, finished in 5 to 38 s.
  - So a response still queued after 60 s is cancelled and sent once more. A second one stuck is an `APIError`, so the job fails and can be retried. A response past `LLM_TIMEOUT` is cancelled too, so it never runs and bills later.
- `AnthropicClient` sends one Messages request with the PDF as a `document` block. A `stop_reason` other than `end_turn` is an `APIError`. Neither client uses a Files API.
- `PromptSpec` joins `spec.json`, `instructions.txt` and `schema.json` from `prompts/<type>/`, and adds `_prompt`, the type, for the usage row. `plata` is the Alpaca prompt with the advisor of the user's own account, and `alpaca` the general one.
