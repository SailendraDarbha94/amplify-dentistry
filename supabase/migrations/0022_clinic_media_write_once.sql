-- 0022_clinic_media_write_once.sql
-- The app now copies photos, consent signatures and licence scans into the clinic-media bucket (0004).
-- Each file is evidence behind a row that is itself never rewritten (a signed consent's hash covers its
-- signature), and every file has its own name, so nothing ever needs to replace one. Members lose the
-- permission to: they may add files and read them. Only the owner may still remove one, by hand; the app
-- never does.

drop policy if exists clinic_media_update_member on storage.objects;
