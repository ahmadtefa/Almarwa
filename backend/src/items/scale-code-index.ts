import { PrismaService } from '../prisma.service';

/**
 * One weighed item per scale code.
 *
 * The save path already refuses a second item with the same scale code. This puts the same rule in the database, so
 * data that arrives another way (an install from before that check, a hand-edited file) cannot hold two items with
 * one code and make a scale label land on the wrong item.
 *
 * It is created here and not in the Prisma schema for one reason: a shop whose data already carries a duplicate must
 * still open. The duplicate check runs first; when it finds any, nothing is created and nothing is changed, and the
 * shop gets a clear warning instead of a program that will not start.
 */
export async function ensureScaleCodeIndex(db: PrismaService): Promise<{ created: boolean; duplicates: string[] }> {
  const dup = await db.$queryRaw<Array<{ scaleCode: string }>>`
    SELECT "scaleCode" FROM "Item"
    WHERE "scaleCode" IS NOT NULL
    GROUP BY "activityId", "scaleCode" HAVING count(*) > 1
    ORDER BY "scaleCode" LIMIT 20`;
  if (dup.length) {
    const list = dup.map(d => d.scaleCode).join('، ');
    console.warn(`كود الميزان متكرر على أكتر من صنف: ${list}. القيد الفريد على كود الميزان مش هيتعمل لحد ما يتصلح، والبرنامج هيفضل يمنع أي تكرار جديد عند الحفظ.`);
    return { created: false, duplicates: dup.map(d => d.scaleCode) };
  }
  await db.$executeRawUnsafe('CREATE UNIQUE INDEX IF NOT EXISTS "Item_activity_scaleCode_unique" ON "Item" ("activityId","scaleCode") WHERE "scaleCode" IS NOT NULL');
  return { created: true, duplicates: [] };
}
