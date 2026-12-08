# LayerCraft 3D — finish the Supabase setup

The shop interface is now in `index.html`. Supabase stores accounts and orders. The SQL schema is in `supabase-setup.sql`.

## 1. Create a Supabase project
1. With a parent or guardian, create a Supabase account and a new project named `layercraft3d`.
2. Choose a nearby region and save the database password somewhere private.
3. Wait until the project finishes provisioning.

## 2. Create the database tables and privacy rules
1. In the Supabase project, open **SQL Editor**.
2. Choose **New query**.
3. Open this repository's `supabase-setup.sql`, copy the entire file, paste it into the SQL editor and run it.
4. The script enables Row Level Security. Customer accounts can read only their own profile and orders; the admin role can view all orders.

## 3. Add LayerCraft3D chat
1. Open Supabase **SQL Editor** and choose **New query**.
2. Open `chat-setup.sql` in this repository, copy the entire file, paste it into the SQL editor, and run it once.
3. This creates the global chat, private messages, online presence support, and message reporting. Global messages can be read by visitors, but only logged-in users can send messages. Private messages are visible only to their two participants and the admin moderation role.

## 4. Configure username sign-in
This first version uses usernames mapped internally to placeholder email addresses; customers do not enter an email address.
1. Open **Authentication** settings / sign-in providers.
2. Keep Email/password sign-in enabled.
3. Turn off email confirmation for this username-only prototype. Otherwise sign-up will wait for a confirmation email that customers do not have.
4. Important: because no real email is collected, there is no password-reset flow yet. Customers must keep their passwords private and safe.

Passwords must be at least 8 characters. Do not use a four-digit PIN for accounts that protect order and apartment details.

## 5. Connect the website
1. In Supabase, open **Project Settings → API Keys** (or the project's **Connect** dialog).
2. Copy the **Project URL** and the **Publishable key** (it begins with `sb_publishable_`). The older `anon` public key also works.
3. In GitHub, edit `index.html`.
4. Find these two lines near the beginning of the main script:
   ```js
   const SUPABASE_URL = "YOUR_SUPABASE_PROJECT_URL";
   const SUPABASE_PUBLISHABLE_KEY = "YOUR_SUPABASE_PUBLISHABLE_KEY";
   ```
5. Replace the placeholders with your Project URL and Publishable key, then commit the change.

**Never put a Supabase Secret key or service-role key in `index.html`.** The publishable key is intended for browser use; database Row Level Security is what protects customer data.

## 6. Make your account the admin
1. Open the published website and create your own customer account first.
2. In Supabase, open **SQL Editor** and run this query, replacing the example username:
   ```sql
   update public.profiles
   set role = 'admin'
   where username = 'YOUR_USERNAME';
   ```
3. Log out and back in on the website. An **Admin** button should appear in the top bar.

Only promote your own account. Never give anyone your Supabase dashboard password or secret key.


New in the chat update: account identifiers displayed in chat use `Username.333@LCgmail.sa.com` for customers and `Adminusername.473@LCgmail.sa.com` for admins. These are fictional LayerCraft identifiers, not real email inboxes. The login field accepts either the username or the displayed fake email; the site's existing private Supabase Auth address remains behind the scenes.

## Current features in this first version
- Colourful, kid-friendly catalogue with sample products and SAR prices.
- Red, blue, black and white PLA colour choices.
- Basket saved in the browser.
- Username/password accounts.
- Checkout with apartment number.
- Customer order history and cancellation requests.
- Admin order list, status changes, and cancellation decisions.

## Important before inviting customers
- Test with a separate customer account first.
- Check that one customer cannot see another customer's orders.
- Apartment numbers are private order data. Do not post screenshots or export lists publicly.
- Arrange deliveries with a parent/guardian and only collect the details needed to complete an order.
- The catalogue and prices are starter examples. Change them to match what you actually make and can safely deliver.
- This is an initial store version: it does not yet include password recovery, online payments, automatic notifications, or stock management. Orders are requests for local delivery, not paid online purchases.
