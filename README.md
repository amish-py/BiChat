<p align="center">
  <img src="logo/logo.png" alt="BiChat logo" width="112">
</p>

<h1 align="center">BiChat</h1>

<p align="center">
  <strong>Conversations that move with people—not through the internet.</strong>
  <br>
  An offline-first Bluetooth chat app with peer-to-peer message relaying and an
  on-device AI assistant.
</p>

<p align="center">
  <a href="https://3qbites.netlify.app"><strong>Team website: 3qbites.netlify.app</strong></a>
</p>

<p align="center">
  <img alt="Flutter" src="https://img.shields.io/badge/Flutter-mobile-111111?style=flat-square&logo=flutter&logoColor=white">
  <img alt="Offline-first" src="https://img.shields.io/badge/MESSAGING-offline--first-111111?style=flat-square">
  <img alt="Bluetooth mesh" src="https://img.shields.io/badge/NETWORK-Bluetooth%20mesh-111111?style=flat-square">
  <img alt="Local encryption" src="https://img.shields.io/badge/STORAGE-AES--256--GCM-111111?style=flat-square">
</p>

<p align="center">
  <em>Built for a world where the network is the people around you.</em>
</p>

---

## What is BiChat?

BiChat lets nearby phones chat directly over Bluetooth Classic. There is no
chat server in the middle: phones discover and connect to one another, exchange
messages, and can pass messages onward through other connected BiChat phones.
That creates a small, local mesh that can carry a message beyond the sender's
direct Bluetooth range when a chain of peers is available.

The app also includes **BitAi**, an assistant that runs on the device using a
bundled language model. Chat and text generation are designed to work without
internet access once the app and model are installed.

## A message finds its way

<p align="center">
  <img src="logo/message-flow.svg" alt="Phone A sends a message to Phone B over Bluetooth Classic. Phone B relays it to Phone C and to Phone D, and Phone D relays it on to Phone C." width="760">
</p>

Each phone forwards a newly received message to its other connected peers, not
back through the link it arrived on. A message ID is tracked to prevent the
same message from circulating repeatedly. Attachments are sent as ordered
chunks and relayed hop by hop as well.

> **Mesh in practice:** phones need to be running BiChat, in the same room,
> discoverable/connected over Bluetooth, and within range of at least one other
> peer in the chain. Relaying is best-effort; it is not a connection to the
> public internet or a guarantee of delivery.

## Made for offline use

- **Direct nearby chat:** public rooms and code-based private rooms communicate
  over Bluetooth Classic RFCOMM.
- **Mesh relaying:** text messages, attachment chunks, reactions, and read
  receipts can be forwarded across connected peers.
- **Rich messages:** share text, photos, files, and voice notes.
- **BitAi, on device:** text prompts are processed locally by the bundled
  Qwen2.5-0.5B-Instruct model; prompts are not sent to a cloud AI service.
- **Private local history:** saved room history and cached attachments are
  encrypted on the phone.

The initial model download and app installation require internet access.
Afterwards, messaging and BitAi text generation do not depend on internet
connectivity. **Image generation is not currently available offline.** A
private-room subscription/payment flow may also need internet access.

## How local encryption works

Persisted chat history and cached attachment files are encrypted with
**AES-256-GCM**. BiChat creates a random 256-bit key and keeps it in the
platform's secure storage (Android Keystore or Apple Keychain). AES-GCM
authenticates the encrypted data as well as protecting its contents; separate
nonces and room/message-specific authentication context help detect tampering
or misplaced encrypted data. Existing plaintext history and cached files are
migrated when their room is opened.

### Important security boundary

This encryption protects **data stored on the device**. Bluetooth chat packets
and relayed attachments are **not end-to-end encrypted** by this local-storage
feature, and exported files are ordinary plaintext files. A private-room code
selects the room; it is not a cryptographic key or a substitute for
end-to-end encryption. Do not treat transport or room membership as
cryptographic protection.

## Build and run

BiChat is a Flutter project. The bundled model is approximately **396 MiB** and
is intentionally not stored in Git because it exceeds GitHub's 100 MiB
per-file limit. Download it and verify its SHA-256 checksum before building:

```sh
sh download_offline_model.sh
flutter pub get
flutter run
```

To build an Android APK:

```sh
flutter build apk --release
```

The first AI request copies the bundled model into private app storage and
loads it locally. Ensure the model is present in `assets/models/` before
building the app. Model source, license, and checksum details are in
[assets/models/README.md](assets/models/README.md).

## Built with

- [Flutter](https://flutter.dev/) for the app and interface
- Bluetooth Classic RFCOMM for nearby peer connections and relay
- [llamadart](https://pub.dev/packages/llamadart) for local language-model inference
- Qwen2.5-0.5B-Instruct Q2_K for offline text generation
- AES-256-GCM and platform secure storage for app-private saved data

## License

BiChat is released under the [BiChat Personal, Non-Commercial, Human-Only Modification License](LICENSE):

- Permitted for personal, non-commercial use by individuals.
- Not allowed for commercial use without written permission.
- May not be modified by AI systems/agents or used for AI model training.

Third-party components retain their own licenses, including the separately
downloaded Qwen2.5-0.5B-Instruct model (Apache-2.0; see
[assets/models/LICENSE-QWEN-2.5.txt](assets/models/LICENSE-QWEN-2.5.txt)).

---

<p align="center">
  <strong>BiChat</strong> · Offline by design. Connected by proximity.
</p>
