// Edge Function: admin-user-recovery
// Redefine senha / troca e-mail de uma conta — SOMENTE administrador geral ativo.
// A chave secreta (service_role) existe só aqui dentro, no servidor do Supabase
// (variável automática SUPABASE_SERVICE_ROLE_KEY). Nunca vai para o navegador.
import { createClient } from "jsr:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "método não permitido" }, 405);

  const url = Deno.env.get("SUPABASE_URL")!;
  const anon = Deno.env.get("SUPABASE_ANON_KEY")!;
  const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
  const authHeader = req.headers.get("Authorization") || "";
  if (!authHeader.startsWith("Bearer ")) return json({ error: "não autenticado" }, 401);

  // 1) Quem chamou? (token do usuário logado no app)
  const callerClient = createClient(url, anon, { global: { headers: { Authorization: authHeader } } });
  const { data: callerData, error: callerErr } = await callerClient.auth.getUser();
  if (callerErr || !callerData?.user) return json({ error: "sessão inválida" }, 401);
  const callerId = callerData.user.id;

  const admin = createClient(url, service);

  // 2) Só administrador geral ATIVO pode.
  const { data: callerProf } = await admin.from("profiles")
    .select("id,role,status,email").eq("id", callerId).maybeSingle();
  if (!callerProf || callerProf.role !== "admin" || callerProf.status !== "active") {
    return json({ error: "somente o administrador geral pode fazer isso" }, 403);
  }

  let body: { action?: string; user_id?: string; password?: string; email?: string };
  try { body = await req.json(); } catch { return json({ error: "pedido inválido" }, 400); }
  const targetId = String(body.user_id || "");
  if (!targetId || targetId === callerId) return json({ error: "conta alvo inválida" }, 400);

  const { data: target } = await admin.from("profiles")
    .select("id,email,display_name,status").eq("id", targetId).maybeSingle();
  if (!target) return json({ error: "conta não encontrada" }, 404);

  async function audit(action: string, detail: string) {
    // Auditoria é registro, não pode derrubar a operação se a tabela faltar.
    try {
      await admin.from("admin_audit_log").insert({
        admin_id: callerId, admin_email: callerProf.email,
        target_id: targetId, target_email: target.email, action, detail,
      });
    } catch (_) { /* tabela opcional */ }
  }

  if (body.action === "reset_password") {
    const password = String(body.password || "");
    if (password.length < 8) return json({ error: "senha temporária precisa ter pelo menos 8 caracteres" }, 400);
    const { error } = await admin.auth.admin.updateUserById(targetId, { password });
    if (error) return json({ error: error.message }, 400);
    await audit("reset_password", "senha redefinida pelo administrador");
    return json({ ok: true });
  }

  if (body.action === "change_email") {
    const email = String(body.email || "").trim().toLowerCase();
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(email)) return json({ error: "e-mail novo inválido" }, 400);
    if (email === String(target.email || "").toLowerCase()) return json({ error: "esse já é o e-mail atual" }, 400);
    const { error } = await admin.auth.admin.updateUserById(targetId, { email, email_confirm: true });
    if (error) return json({ error: error.message }, 400);
    await admin.from("profiles").update({ email }).eq("id", targetId);
    await audit("change_email", `e-mail trocado de ${target.email} para ${email}`);
    return json({ ok: true, email });
  }

  return json({ error: "ação desconhecida" }, 400);
});
