import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const catalog: Record<number, { name: string; price: number }> = {
  1: { name: "Bendy Axolotl", price: 12 },
  2: { name: "Articulated Snake", price: 10 },
  3: { name: "Mini Fidget Spinner", price: 8 },
  4: { name: "Clicky Fidget", price: 9 },
  5: { name: "Mini Turtle", price: 8 },
  6: { name: "Star Keychain", price: 6 },
  7: { name: "Mini Desk Gadget", price: 12 },
  8: { name: "Bendy Octopus", price: 14 },
  9: { name: "Heart Keychain", price: 6 },
};

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return Response.json({ error: "Method not allowed." }, { status: 405, headers: corsHeaders });

  try {
    const auth = req.headers.get("Authorization") || "";
    const token = auth.replace(/^Bearer\s+/i, "");
    if (!token) return Response.json({ error: "Please log in first." }, { status: 401, headers: corsHeaders });

    const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const admin = createClient(supabaseUrl, serviceKey);
    const { data: authData, error: authError } = await admin.auth.getUser(token);
    if (authError || !authData.user) return Response.json({ error: "Your login session is invalid. Please log in again." }, { status: 401, headers: corsHeaders });

    const body = await req.json();
    const apartment = String(body.apartment_number || "").trim();
    if (!apartment || apartment.length > 20) return Response.json({ error: "Enter a valid apartment number." }, { status: 400, headers: corsHeaders });
    if (!Array.isArray(body.items) || body.items.length < 1 || body.items.length > 30) return Response.json({ error: "Your basket is empty or too large." }, { status: 400, headers: corsHeaders });

    const allowedColors = ["Red", "Blue", "Black", "White"];
    const safeItems = [];
    let total = 0;
    for (const item of body.items) {
      const id = Number(item.id);
      const qty = Number(item.qty);
      if (!Number.isInteger(qty) || qty < 1 || qty > 20) {
        return Response.json({ error: "One of the basket item quantities is invalid." }, { status: 400, headers: corsHeaders });
      }

      if (id === 10) {
        const chosenColors = item.colors;
        if (!Array.isArray(chosenColors) || chosenColors.length !== 3 || chosenColors.some((c) => !allowedColors.includes(String(c)))) {
          return Response.json({ error: "Choose a valid colour for each of the three mystery items." }, { status: 400, headers: corsHeaders });
        }
        const picks = [];
        for (let box = 0; box < qty; box++) {
          for (let slot = 0; slot < 3; slot++) {
            const productIds = Object.keys(catalog).map(Number);
            const randomId = productIds[Math.floor(Math.random() * productIds.length)];
            const randomProduct = catalog[randomId];
            picks.push(randomProduct.name + " (" + chosenColors[slot] + ")");
          }
        }
        total += 22 * qty;
        safeItems.push({
          id: 10,
          name: "Mystery Box — " + picks.join(", "),
          qty,
          color: chosenColors.join(", "),
          unit_price: 22
        });
        continue;
      }

      const color = String(item.color || "");
      const product = catalog[id];
      if (!product || !allowedColors.includes(color)) {
        return Response.json({ error: "One of the basket items is invalid. Please refresh the shop and try again." }, { status: 400, headers: corsHeaders });
      }
      total += product.price * qty;
      safeItems.push({ id, name: product.name, qty, color, unit_price: product.price });
    }

    const { data: profile, error: profileError } = await admin
      .from("profiles").select("username,loyalty_points").eq("id", authData.user.id).single();
    if (profileError || !profile) return Response.json({ error: "Your customer profile could not be found." }, { status: 400, headers: corsHeaders });

    const pointsToRedeem = Number(body.points_to_redeem || 0);
    if (!Number.isInteger(pointsToRedeem) || pointsToRedeem < 0 || pointsToRedeem % 10 !== 0) return Response.json({ error: "Points must be redeemed in multiples of 10." }, { status: 400, headers: corsHeaders });
    if (pointsToRedeem > Number(profile.loyalty_points || 0)) return Response.json({ error: "You do not have enough loyalty points." }, { status: 400, headers: corsHeaders });
    if (pointsToRedeem / 10 > total) return Response.json({ error: "You cannot redeem more points than the order total allows." }, { status: 400, headers: corsHeaders });

    const { error: updateProfileError } = await admin
      .from("profiles").update({ apartment_number: apartment }).eq("id", authData.user.id);
    if (updateProfileError) throw updateProfileError;

    const { data: order, error: orderError } = await admin
      .from("orders")
      .insert({
        user_id: authData.user.id,
        customer_username: profile.username,
        apartment_number: apartment,
        items: safeItems,
        total,
        points_redeemed: pointsToRedeem,
        status: "New",
        payment_method: "cash_on_delivery",
        payment_status: "unpaid",
      })
      .select("id,total,items")
      .single();
    if (orderError) throw orderError;

    return Response.json({ order }, { headers: { ...corsHeaders, "Content-Type": "application/json" } });
  } catch (error) {
    console.error("create-checkout-order:", error);
    return Response.json({ error: error instanceof Error ? error.message : "Could not create your order." }, { status: 500, headers: corsHeaders });
  }
});
