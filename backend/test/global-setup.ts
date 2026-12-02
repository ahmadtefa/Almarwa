import { PrismaClient } from '@prisma/client';
/**
 * The old specs were written for one shop and send activity 1. A fresh CI database (prisma db push) has no
 * activity row yet, so make sure the first one exists before any spec runs. On a database that already has one this does nothing.
 */
export default async function globalSetup() {
  const db = new PrismaClient();
  try {
    await db.$executeRawUnsafe(`INSERT INTO "Activity" (name) SELECT 'النشاط الأساسي' WHERE NOT EXISTS (SELECT 1 FROM "Activity")`);
  } finally { await db.$disconnect(); }
}
