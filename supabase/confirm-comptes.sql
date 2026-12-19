-- À exécuter une fois dans Supabase > SQL Editor, APRÈS avoir désactivé « Confirm email »
-- (Authentication > Sign In / Providers > Email). Débloque les clients inscrits qui attendaient l'email de confirmation.
update auth.users set email_confirmed_at = now() where email_confirmed_at is null;
