alter table "public"."whatsapp_web_pairings" drop constraint "whatsapp_web_pairings_user_id_fkey";

alter table "public"."whatsapp_web_pairings" alter column "user_id" drop not null;

alter table "public"."whatsapp_web_pairings" add constraint "whatsapp_web_pairings_user_id_fkey" FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE SET NULL not valid;

alter table "public"."whatsapp_web_pairings" validate constraint "whatsapp_web_pairings_user_id_fkey";
