import express from 'express';
import cors from 'cors';
import helmet from 'helmet';
import { env } from './config/env.js';
import { supabaseAdmin } from './config/supabase.js';

const app = express();

app.use(helmet());
app.use(
  cors({
    origin: env.frontendUrl,
    credentials: true,
  })
);
app.use(express.json({ limit: '1mb' }));

app.get('/health', async (_req, res) => {
  try {
    const { error } = await supabaseAdmin.from('hospitals').select('id').limit(1);
    if (error) {
      res.status(500).json({ status: 'degraded', database: error.message });
      return;
    }
    res.json({ status: 'ok', database: 'connected' });
  } catch (err) {
    res.status(500).json({
      status: 'error',
      database: err instanceof Error ? err.message : 'Unknown error',
    });
  }
});

app.listen(env.port, () => {
  console.log(`API server running on http://localhost:${env.port}`);
});
