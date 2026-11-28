# App Store Connect: ACP for Foundation Models

Metadata and review notes for the TestFlight beta. Bundle ID `com.willswire.fm-acp`.

## Listing

- **Name:** ACP for Foundation Models
- **Subtitle:** Apple's model as a Zed agent
- **Category:** Developer Tools
- **Keywords:** zed,agent,acp,coding,assistant,foundation models,private cloud compute,editor
- **Support / marketing URL:** https://github.com/willswire/ACP-for-Foundation-Models
- **Feedback:** TestFlight feedback, or GitHub issues.

## Beta app description

ACP for Foundation Models brings Apple's Foundation Model to the Zed editor's agent panel, on Private Cloud Compute or on your Mac.

Ask questions about your code, have the agent read and search your project, and review its edits as diffs before they're applied. The agent can also propose shell commands, such as git or your tests; Zed runs each one in its terminal after you approve it. Pick PCC (with Light or Deep reasoning) or the on-device System model for each thread. Threads pick up where you left off, even after you restart Zed.

Requires a Mac with Apple silicon, macOS 27 or later, Apple Intelligence turned on, and the Zed editor.

## What to Test

1. Open Foundation Models ACP. Under Models, Private Cloud Compute and On-Device should say Ready.
2. Under Folder Access, add the folder that holds your projects.
3. In Zed, add the agent with the settings under Zed › Set Up by Hand (Copy Settings, then paste into Zed's settings.json). Quit and reopen Zed.
4. Open a project, start a new Foundation Models thread, and try:
   - questions about the code, and an edit (accept or reject the diff);
   - a command, such as "show me git status";
   - switching the Model picker between PCC and System, and Reasoning between Light and Deep;
   - quitting and reopening Zed: the thread should come back.

Report anything that fails, with the thread's steps if you can.

## Review notes

ACP for Foundation Models is an agent for code editors that speak the Agent Client Protocol (ACP), such as Zed (zed.dev). It runs Apple's Foundation Model on Private Cloud Compute or on-device.

- Opened normally, the app shows a setup window: model availability and the PCC quota, the folders the agent may list and search (granted with the standard open panel and kept as security-scoped bookmarks), and the settings that add the agent to Zed.
- Started by the editor with `--acp`, it shows no UI: the editor runs the app's executable and exchanges messages with it over standard input and output. All Foundation Models requests are made by the app itself.
- When the user approves a shell command the agent proposes, the editor runs it in its own terminal. The app never starts processes itself.
- The app has no account of its own. It needs Apple Intelligence turned on.

To review: open the app and add a folder containing a code project; install Zed; copy the settings from Zed › Set Up by Hand into Zed's settings.json (command `/Applications/Foundation Models ACP.app/Contents/MacOS/fm-acp`, argument `--acp`); quit and reopen Zed; open the project and start a Foundation Models thread in the agent panel.

## App Privacy

- **Data collection:** Data Not Collected. On PCC, prompts go to Apple's Private Cloud Compute, not to the developer; on-device prompts stay on the Mac. The developer runs no servers and has no analytics.
- **Privacy manifest:** `App/PrivacyInfo.xcprivacy` (UserDefaults CA92.1, file timestamps C617.1; no tracking).
- **Privacy policy:** the app stores conversations and folder permissions only on the Mac, inside its sandbox container, and deletes saved conversations 30 days after last use; prompts are processed by Apple's Private Cloud Compute or on-device; the developer collects nothing.

## Export compliance

`ITSAppUsesNonExemptEncryption` is `NO`: the app implements no encryption and makes no network requests of its own (Private Cloud Compute traffic is handled by Apple's frameworks).

## Entitlement justifications

From `App/FoundationModelsACP.entitlements`.

- **`com.apple.security.app-sandbox`**: The app runs fully sandboxed. When the editor starts it as an agent, it reads and writes project files only by asking the editor over ACP, and touches the disk directly only for its own container and folders the user granted. Shell commands the user approves run in the editor's terminal; the app never starts processes itself.
- **`com.apple.security.files.user-selected.read-only`**: In the app's window, the user picks project folders with the standard open panel (Folder Access › Add Folder…). The agent lists and searches files there and reads the project's AGENTS.md instructions file. Access is read-only because all edits go through the editor, which shows each change as a diff for the user to accept.
- **`com.apple.security.files.bookmarks.app-scope`**: The editor launches the agent as a separate process, often long after the user granted a folder, and again after every restart. The app keeps an app-scoped, read-only bookmark for each granted folder so the agent can reopen exactly those folders. Removing a folder in the window deletes its bookmark.
- **`com.apple.developer.private-cloud-compute`**: The app runs Apple's Foundation Model on Private Cloud Compute through the FoundationModels framework (`PrivateCloudComputeLanguageModel`). The on-device model (`SystemLanguageModel`) needs no entitlement. The app makes no other model or network requests.

The app doesn't request `com.apple.security.network.client`: Private Cloud Compute traffic goes through Apple's frameworks.

## Before external release

- [ ] Privacy policy URL.
- [ ] TestFlight build tested on a second Mac.
