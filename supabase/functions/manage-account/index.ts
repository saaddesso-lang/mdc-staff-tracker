// Creates, resets, disables and enables employee logins. Only an active supervisor may call it.
import { createClient } from "npm:@supabase/supabase-js@2.121.0";

const LOGIN_DOMAIN = "staff.mdc.invalid"; // never receives mail; must match index.html
const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};
const reply = (status: number, body: unknown) => Response.json(body, { status, headers: CORS });

const secretKeys = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}");
const db = createClient(
  Deno.env.get("SUPABASE_URL")!,
  secretKeys.default ?? Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  { auth: { persistSession: false, autoRefreshToken: false } },
);

function newPassword() {
  const chars = "abcdefghjkmnpqrstuvwxyzABCDEFGHJKMNPQRSTUVWXYZ23456789"; // no look-alikes
  const pick = () => {
    let n: number;
    do n = crypto.getRandomValues(new Uint8Array(1))[0]; while (n >= 256 - (256 % chars.length));
    return chars[n % chars.length];
  };
  for (;;) {
    const p = Array.from({ length: 12 }, pick).join("");
    if (/[a-z]/.test(p) && /[A-Z]/.test(p) && /\d/.test(p)) return p;
  }
}

async function handle(req: Request) {
  const token = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
  const { data: caller } = await db.auth.getUser(token);
  if (!caller?.user) return reply(401, { error: "Not signed in" });
  const { data: me } = await db.from("profiles").select("role,active").eq("user_id", caller.user.id).maybeSingle();
  if (me?.role !== "admin" || !me.active) return reply(403, { error: "Supervisor only" });

  const { action, staff_id, active } = await req.json();
  if (typeof staff_id !== "string") return reply(400, { error: "staff_id is required" });
  const { data: person, error: personError } = await db.from("staff").select("id,name,iqama_no").eq("id", staff_id).maybeSingle();
  if (personError) throw personError;
  if (!person) return reply(404, { error: "Employee not found" });
  const { data: account, error: accountError } = await db.from("profiles").select("user_id,role,login_id").eq("staff_id", staff_id).maybeSingle();
  if (accountError) throw accountError;

  if (action === "create") {
    if (account) return reply(409, { error: "This employee already has an account" });
    const iqama = (person.iqama_no ?? "").toLowerCase();
    const login_id = /^[a-z0-9]{4,20}$/.test(iqama) ? iqama : "mdc" + person.id.replaceAll("-", "").slice(0, 7);
    const password = newPassword();
    const { data, error } = await db.auth.admin.createUser({ email: `${login_id}@${LOGIN_DOMAIN}`, password, email_confirm: true });
    if (error) throw error;
    const { error: profileError } = await db.from("profiles").insert({ user_id: data.user.id, login_id, staff_id });
    if (profileError) {
      await db.auth.admin.deleteUser(data.user.id);
      throw profileError;
    }
    return reply(200, { login_id, password });
  }

  if (!account || account.role !== "employee") return reply(404, { error: "No employee account" });
  if (action === "reset") {
    const password = newPassword();
    const { error } = await db.auth.admin.updateUserById(account.user_id, { password });
    if (error) throw error;
    const { error: flagError } = await db.from("profiles").update({ must_change_password: true }).eq("user_id", account.user_id);
    if (flagError) throw flagError;
    return reply(200, { login_id: account.login_id, password });
  }
  if (action === "set_active" && typeof active === "boolean") {
    // The profile flag is what cuts data access at once; the ban stops new sign-ins.
    const { error } = await db.from("profiles").update({ active }).eq("user_id", account.user_id);
    if (error) throw error;
    const { error: banError } = await db.auth.admin.updateUserById(account.user_id, { ban_duration: active ? "none" : "876000h" });
    if (banError) throw banError;
    return reply(200, { active });
  }
  return reply(400, { error: "Unknown action" });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return reply(405, { error: "POST only" });
  try {
    return await handle(req);
  } catch (e) {
    console.error(e);
    return reply(500, { error: (e as Error)?.message ?? "Unexpected error" });
  }
});
