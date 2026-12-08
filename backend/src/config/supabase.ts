import { createClient } from '@supabase/supabase-js';
import { env } from './env.js';

// Admin client (bypasses RLS) — strictly for trusted server-side matching, cron & verification
export const supabaseAdmin = createClient(env.supabaseUrl, env.supabaseServiceRoleKey, {
  auth: {
    autoRefreshToken: false,
    persistSession: false,
  },
});

// Verifies a user's JWT from the Authorization header
export async function getAuthenticatedUser(authHeader?: string) {
  if (!authHeader?.startsWith('Bearer ')) {
    return null;
  }
  const token = authHeader.slice(7).trim();
  if (!token) return null;

  const { data, error } = await supabaseAdmin.auth.getUser(token);
  if (error || !data.user) return null;
  return data.user;
}
