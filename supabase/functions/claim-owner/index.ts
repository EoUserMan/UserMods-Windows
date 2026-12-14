import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
const cors = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type", "Access-Control-Allow-Methods": "POST, OPTIONS" };
Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return Response.json({ error: "Method not allowed" }, { status: 405, headers: cors });
  const url = Deno.env.get("SUPABASE_URL");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const expectedId = Deno.env.get("OWNER_ID");
  const expectedPassword = Deno.env.get("OWNER_MASTER_PASSWORD");
  if (!url || !serviceKey || !expectedId || !expectedPassword) return Response.json({ error: "Owner verification is not configured." }, { status: 503, headers: cors });
  const token = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
  if (!token) return Response.json({ error: "Sign in first." }, { status: 401, headers: cors });
  const admin = createClient(url, serviceKey, { auth: { persistSession: false } });
  const { data: { user }, error: userError } = await admin.auth.getUser(token);
  if (userError || !user) return Response.json({ error: "Invalid session." }, { status: 401, headers: cors });
  let body: { owner_id?: string; master_password?: string };
  try { body = await req.json(); } catch { return Response.json({ error: "Invalid JSON." }, { status: 400, headers: cors }); }
  if (body.owner_id !== expectedId || body.master_password !== expectedPassword) return Response.json({ error: "Owner credentials do not match." }, { status: 403, headers: cors });
  const { error } = await admin.auth.admin.updateUserById(user.id, { app_metadata: { ...(user.app_metadata ?? {}), role: "owner" } });
  if (error) return Response.json({ error: "Could not activate owner role." }, { status: 500, headers: cors });
  return Response.json({ success: true, role: "owner" }, { headers: cors });
});
