---
paths:
  - "bin/cfdi"
  - "bin/cfdi-fetch"
  - "cfdi/*"
  - "test/cfdi/*"
  - "test/fixtures/sat/*"
---

# `bin/cfdi` (`cfdi/`)

`bin/cfdi` runs on the person's laptop. It brings their tax documents from the SAT's Descarga Masiva web service, with their e.firma, and sends each XML to Frijolero. It is plain Ruby (3.2 or newer) with no gem, and it is not part of the app: `cfdi/` requires nothing of `lib/` or `app/`, and `.dockerignore` keeps it out of the image. See `cfdi.md` for what the app does with a document.

The rule that the rest follows: the e.firma stays on the laptop. No code in `app/` or `lib/` reads a `.cer`, a `.key` or their password, and none must. In `cfdi/`, only `Efirma` holds the key, only a signature leaves it, and `Frijolero` (the client of the app) gets XML and nothing else.

## A run

`bin/cfdi` with no arguments (`Cli#sync`):

1. It opens the e.firma and the token (`Vault`), and asks Frijolero for the RFC of the ledger and the day of its latest document of each kind (`GET /api/cfdi`). An e.firma of another RFC stops the run before the SAT.
2. For each kind (received, issued, retenciones) it presents one request to the SAT: from 3 days before that latest day, because an invoice can get its stamp 72 hours late, to yesterday. A ledger with no document of a kind asks for six years, which is as far as the SAT goes.
3. It asks how each request goes: after 15 seconds, then less often, then every 5 minutes. A finished request has packages, which are zips. It saves each zip in the folder of the settings.
4. It sends each XML of the zips to `POST /api/cfdi`, and lists the new documents.

A run ends with status 0 when everything went, 1 when something failed (also when the SAT refused one request and the rest went), and 130 when the person stopped it. When the SAT part took more than a minute, macOS shows a notification at its end.

`bin/cfdi subir <zip or folder>…` does only step 4, for XML that the person has. `bin/cfdi configurar` asks the questions of the first run again.

## The SAT's limits (`Download`, `Requests`)

- The SAT gives the XML of the same days twice, and never again (code 5002), and a package twice too. The limit is for a request with the same dates, so a weekly run never meets it: its dates change. Source: the comments of satcfdi, and one article. The SAT's own text was not found.
- So a request is presented once, at the start of a run, and nothing presents one again in that run. A failure after that only waits and asks again. Do not add a retry that presents a request.
- `Requests` keeps each request in `solicitudes.json` of the zips folder. A request that still waits when the run stops goes on in the next run, with the id that it has. A request that got its answer is the guard: the same kind and the same days are not asked again, so two runs on one day spend nothing.
- An answer that says neither "finished" nor "rejected" keeps the request waiting. A request marked as failed by mistake would be presented again.
- A zip that is on disk is not downloaded again. A zip counts as sent only after every XML of the run went, so a run that Frijolero cut sends its zips again at the next run. That is safe: a document that the ledger has changes nothing.
- An XML request asks for the valid documents only. Metadata is the list, with the cancelled ones, and it has no limit: the test of the first run presents one, so a mistake in the setup spends nothing.

## The messages (`SatMessages`, `Sat`)

- The service is SOAP with a signature over a canonical form of a part of the message. `SatMessages` has no XML library: each message is a string that is already in that form.
- The messages are held, byte for byte, to the ones of satcfdi 26.12.1, the Python library that `bin/cfdi-fetch` used and the SAT accepted in December 2026. `test/fixtures/sat/reference.py` makes them with that library and the throwaway key of the folder, and `test/cfdi/sat_messages_test.rb` compares. An RSA-SHA1 signature has one value for one text and one key, so an equal message is an equal signature. Change nothing there by taste.
- Not proven until a real run: the HTTP calls and how `Sat` reads the SAT's answers. The tests use answers written by hand from what satcfdi reads. The dates of a request are a day and an hour (`2026-12-01T00:00:00`); `bin/cfdi-fetch` sent only the day.
- `bin/cfdi-fetch` (Python, `uv`) is the old way and stays until `bin/cfdi` has done one real run. Then delete it, and keep `reference.py`.
- The retenciones are another host with the same messages, and their own sign-in. A token of the SAT serves five minutes.

## The settings and 1Password (`Settings`, `Vault`, `OnePassword`, `Setup`)

- `~/.config/frijolero/cfdi.json` says where each thing is: the URL, the zips folder, and for the certificate, the key, the password and the token, a reference of 1Password (`op://…`) or, for the first two, a path. The password of the e.firma is never in the file: without a reference, the run asks for it. A token that is not in 1Password is in the file, which only its owner can read.
- `OnePassword` runs `op`. The person unlocks 1Password, and the tool never sees how. Nothing writes the bytes of a secret to disk.
- `Setup` checks each answer on the spot: it opens the key with the password, and asks Frijolero for the RFC of the token's ledger, which must be the one of the e.firma.
- A file of an item is read as `op://<vault id>/<item id>/<file id>`. That form was not tried against a real vault: the check of the setup shows the error of `op` when it does not work.

## The screen (`Ui`)

- The text is Spanish. In a terminal there are colors (not with `NO_COLOR`) and a block of lines that is drawn again in place. Into a file or a pipe, a line of the block goes once per change, with no spinner and no clock.
- A question with nobody to answer (the input ended) stops the run as Ctrl-C does. An empty answer would make a question that asks again ask forever.
- Each waiting request says three things: what happens, for how long, and when the next check is. The person asked for this in December 2026: the first script said too little.
