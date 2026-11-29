import { test } from 'node:test';
import assert from 'node:assert';

test('liveness returns ok', async () => {
  const res = await fetch('http://localhost:8080/healthz');
  assert.equal(res.status, 200);
});

// Run with: node --test
