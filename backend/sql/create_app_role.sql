-- Dedicated login role for the album_catalog backend.
--
-- The backend previously shared the `musicbrainz` role with other tools on the
-- server; when another project rotated that role's password, the backend lost
-- database access. This role is used by album_catalog only.
--
-- Run on the server as the postgres superuser (idempotent, safe to re-run):
--   sudo -u postgres psql -v ON_ERROR_STOP=1 -f backend/sql/create_app_role.sql
-- Then set its password interactively (never put it on the command line):
--   sudo -u postgres psql -c '\password album_catalog'
--
-- Access granted:
--   vinyl_catalog: read/write on albums and tracks (+ their id sequences)
--   musicbrainz:   read-only on the musicbrainz schema

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'album_catalog') THEN
        CREATE ROLE album_catalog LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE;
    END IF;
END
$$;

-- ---------------------------------------------------------------- vinyl_catalog
\connect vinyl_catalog
GRANT CONNECT ON DATABASE vinyl_catalog TO album_catalog;
GRANT USAGE ON SCHEMA public TO album_catalog;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.albums, public.tracks TO album_catalog;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO album_catalog;

-- ---------------------------------------------------------------- musicbrainz
\connect musicbrainz
GRANT CONNECT ON DATABASE musicbrainz TO album_catalog;
GRANT USAGE ON SCHEMA musicbrainz TO album_catalog;
GRANT SELECT ON ALL TABLES IN SCHEMA musicbrainz TO album_catalog;
