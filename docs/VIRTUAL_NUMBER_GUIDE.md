# Aphrodite Connect — Virtual Phone Number Configuration

Aphrodite never fabricates numbers or messages. It connects to a telecommunications provider
account **you** own. Version 0.1.6 supports **Twilio**.

## 1. Create the provider account
1. Sign up at twilio.com and upgrade from trial if you want to receive SMS from any sender.
2. Buy a number with SMS capability (Console › Phone Numbers), or buy it from inside Aphrodite
   (Connect › number icon › Search & show prices) after connecting.

## 2. Create a scoped API key (do not use the master Auth Token)
Console › Account › API keys & tokens › Create API key › **Standard**. Note the **SID (SK…)**
and **Secret** (shown once), and your **Account SID (AC…)**.

## 3. Connect in Aphrodite
Connect tab › *Connect Twilio account* › paste the three values › *Verify & connect*.
Credentials are stored in the iOS Keychain (this device only) and sent only to `api.twilio.com`
/ `pricing.twilio.com`.

## 4. Using the inbox
* Owned numbers show ownership status and SMS capability; tap one to view its inbox.
* Pull to refresh; the inbox also refreshes every 20 s while open (**Mode A**).
* Search, swipe to delete (deletes at the provider), open a message to copy it or its detected
  verification code (clipboard is local-only and expires after 2 minutes).
* Notifications: Settings › Communications. Previews are off by default; codes are hidden on the
  lock screen unless you enable them.

## Mode B — background push (not active in this build)
Requires infrastructure Aphrodite cannot ship inside an IPA:
a server that receives Twilio's incoming-message webhook, an APNs key/certificate, an app signed
with the `aps-environment` entitlement, and device-token registration. This is documented as
*blocked* for 0.1.6.

## Costs
Number rental and per-message fees are billed by your provider. Aphrodite fetches live prices from
the provider's Pricing API and requires explicit confirmation before any purchase.

## Strict offline mode
Turning it on disables all telecommunications features (nothing is simulated).

## Acceptable use
Use the number only with services that permit virtual numbers. Disposable-number rotation, bulk
account creation, account-limit evasion and verification bypassing are not supported.

## Development test messages
Settings › Developer test mode enables a button that inserts messages labelled
"[TEST MESSAGE — NOT A REAL SMS]". They are visibly marked everywhere.
