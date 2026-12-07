import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return Response.json({ error: "Method not allowed." }, { status: 405, headers: corsHeaders });

  try {
    const auth = req.headers.get("Authorization") || "";
    const token = auth.replace(/^Bearer\s+/i, "");
    if (!token) return Response.json({ error: "Please log in to verify this payment." }, { status: 401, headers: corsHeaders });

    const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const moyasarSecret = Deno.env.get("MOYASAR_SECRET_KEY");
    if (!moyasarSecret) throw new Error("The store admin has not configured the Moyasar secret key yet.");

    const admin = createClient(supabaseUrl, serviceKey);
    const { data: authData, error: authError } = await admin.auth.getUser(token);
    if (authError || !authData.user) return Response.json({ error: "Your login session is invalid. Please log in again." }, { status: 401, headers: corsHeaders });

    const body = await req.json();
    const orderId = String(body.order_id || "");
    const paymentId = String(body.payment_id || "");
    if (!/^[0-9a-f-]{36}$/i.test(orderId) || !/^[0-9a-f-]{36}$/i.test(paymentId)) {
      return Response.json({ error: "The payment return details are incomplete." }, { status: 400, headers: corsHeaders });
    }

    const { data: order, error: orderError } = await admin
      .from("orders").select("id,user_id,total,payment_status,moyasar_payment_id")
      .eq("id", orderId).eq("user_id", authData.user.id).single();
    if (orderError || !order) return Response.json({ error: "This order does not belong to your account." }, { status: 404, headers: corsHeaders });

    const basic = btoa(moyasarSecret + ":");
    const response = await fetch("https://api.moyasar.com/v1/payments/" + encodeURIComponent(paymentId), {
      headers: { Authorization: "Basic " + basic, Accept: "application/json" },
    });
    const payment = await response.json();
    if (!response.ok) {
      console.error("Moyasar lookup failed:", payment);
      return Response.json({ error: "Moyasar could not verify this payment. Please contact the store admin." }, { status: 502, headers: corsHeaders });
    }

    const expectedAmount = Math.round(Number(order.total) * 100);
    if (
      payment.metadata?.order_id !== order.id ||
      Number(payment.amount) !== expectedAmount ||
      payment.currency !== "SAR"
    ) {
      return Response.json({ error: "The payment details do not match this order." }, { status: 400, headers: corsHeaders });
    }

    const nextStatus = payment.status === "paid" ? "paid" : payment.status === "failed" ? "failed" : "pending";
    const update = await admin.from("orders").update({
      payment_status: nextStatus,
      moyasar_payment_id: payment.id,
    }).eq("id", order.id).eq("user_id", authData.user.id);
    if (update.error) throw update.error;

    return Response.json({
      verified: nextStatus === "paid",
      payment_status: nextStatus,
      message: nextStatus === "paid"
        ? "Payment confirmed. Your order is paid!"
        : nextStatus === "failed"
          ? "The payment was not successful. You can try placing the order again."
          : "Payment is still being processed. Check your orders again shortly.",
    }, { headers: { ...corsHeaders, "Content-Type": "application/json" } });
  } catch (error) {
    console.error("verify-moyasar-payment:", error);
    return Response.json({ error: error instanceof Error ? error.message : "Could not verify payment." }, { status: 500, headers: corsHeaders });
  }
});
