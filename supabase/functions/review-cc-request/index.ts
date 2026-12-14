// Supabase Edge Function: review-cc-request
// Deploy with: supabase functions deploy review-cc-request
// Required secrets: SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return new Response("Method not allowed", { status: 405, headers: corsHeaders });

  const url = Deno.env.get("SUPABASE_URL");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const authHeader = req.headers.get("Authorization");
  if (!url || !serviceKey || !authHeader) {
    return Response.json({ error: "Server configuration or authorization missing." }, { status: 500, headers: corsHeaders });
  }

  const admin = createClient(url, serviceKey, { auth: { persistSession: false } });
  const token = authHeader.replace(/^Bearer\s+/i, "");
  const { data: { user }, error: userError } = await admin.auth.getUser(token);
  if (userError || !user || user.app_metadata?.role !== "owner") {
    return Response.json({ error: "Owner permission required." }, { status: 403, headers: corsHeaders });
  }

  let body: { request_id?: string; decision?: string };
  try { body = await req.json(); } catch {
    return Response.json({ error: "Invalid JSON." }, { status: 400, headers: corsHeaders });
  }
  const requestId = body.request_id;
  const decision = body.decision;
  if (!requestId || !/^[0-9a-f-]{36}$/i.test(requestId) || !["approved", "rejected"].includes(decision ?? "")) {
    return Response.json({ error: "Invalid request_id or decision." }, { status: 400, headers: corsHeaders });
  }

  const { data, error } = await admin.from("cc_requests")
    .update({ status: decision, reviewed_by: user.id, reviewed_at: new Date().toISOString() })
    .eq("id", requestId).eq("status", "pending")
    .select("id,status").maybeSingle();

  if (error) return Response.json({ error: error.message }, { status: 500, headers: corsHeaders });
  if (!data) return Response.json({ error: "Request not found or already reviewed." }, { status: 409, headers: corsHeaders });
  return Response.json({ success: true, request: data }, { headers: corsHeaders });
});
