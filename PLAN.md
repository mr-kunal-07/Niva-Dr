# Niva clinic portal

One private outpatient practice, one doctor. React with TypeScript for responsive screens, Go for authenticated JSON APIs and a reminder worker, and a private PostgreSQL schema in Supabase. The browser never connects directly to PostgreSQL. India time determines day boundaries. No patient signup, billing, prescription generation, or inbound chatbot in this release.

1. Set up the first doctor from the local machine. Store a bcrypt password hash and short-lived revocable cookie sessions. Restrict the app's database role to named tables.
2. Register patient demographics, medical background and separate messaging permissions. Search on ID, name and phone. A shared family number is valid. Use optimistic concurrency, ID-confirmed permanent patient deletion and an audit trail. Retain access to previously archived patients.
3. Keep a dated visit timeline, including reason, diagnosis, treatment and precautions. Report active profiles, new registrations, visits and unique patients seen for the chosen period. Count a visit only when saved.
4. Schedule a reminder per consented channel with a return date and explicit send time. Disable delivery until configured, avoid duplicate sends, surface status and reconcile provider results. Never put visit details in messages.
5. Test auth and session expiry, CRUD and validation, scheduling, aggregate counts and responsive navigation with synthetic data in an isolated database. Validate Supabase permissions and connectivity separately. Production rollout requires HTTPS, protected secrets, tested restores, consent review and approved senders.
