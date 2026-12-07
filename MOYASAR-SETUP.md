# LayerCraft 3D — Moyasar setup

This checkout uses the Moyasar hosted payment form. Card details are entered directly into Moyasar; they are not collected or stored by the shop.

## 1. Run the database migration

In the Supabase Dashboard, open **SQL Editor → New query**. Paste and run the complete contents of `moyasar-payment-setup.sql`.

## 2. Add the Moyasar secret on Supabase

A parent/guardian who manages the merchant account should obtain the **test** API keys from the Moyasar dashboard first.

In Supabase Dashboard, open **Edge Functions → Secrets** and add:

- Name: `MOYASAR_SECRET_KEY`
- Value: the Moyasar **test secret key** (`sk_test_...`)

Never put this secret key in `index.html`, GitHub, or a chat message. Supabase supplies the service-role key to Edge Functions; it must also remain server-side.

## 3. Deploy the Edge Functions

Install the Supabase CLI, sign in, then run these commands from the repository folder:

```sh
supabase login
supabase functions deploy create-checkout-order --project-ref zlbygycqhtyhsvqtiszc
supabase functions deploy verify-moyasar-payment --project-ref zlbygycqhtyhsvqtiszc
```

The functions verify the signed-in customer, calculate prices on the server, and verify the payment with Moyasar before an order is marked paid.

## 4. Add the publishable test key

Open `index.html` and replace:

```js
const MOYASAR_PUBLISHABLE_KEY="PASTE_MOYASAR_PUBLISHABLE_KEY_HERE";
```

with the parent's Moyasar **test publishable key** (`pk_test_...`). A publishable key is designed for browser use; do not use a secret key here.

Commit the change to GitHub. GitHub Pages will publish the update.

## 5. Test before going live

Use Moyasar's test mode and test cards from its official documentation. Do not accept real customer payments until the parent has completed merchant verification, configured the live keys, and tested a complete payment and return flow.

## Current scope

- Card checkout through Moyasar, with Visa, Mastercard and mada networks enabled in the form.
- Server-side price calculation and payment verification.
- Customer and admin order views show payment status.
- The admin interface blocks printing, ready, or delivered status until the order is marked paid.
- Bank transfer is not active yet. It needs parent-managed bank instructions and a separate confirmation workflow.
