ALTER TABLE public.keluarga
  ADD COLUMN IF NOT EXISTS gang text;

ALTER TABLE public.keluarga
  ADD COLUMN IF NOT EXISTS status_hunian text NOT NULL DEFAULT 'Warga Tetap';

