ALTER TABLE niva.visits
  ADD COLUMN IF NOT EXISTS follow_up date CHECK (follow_up >= visited_on);
