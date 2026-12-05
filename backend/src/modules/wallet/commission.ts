import { PrismaService } from '../../common/infra';

/** Platform share (%) of a paid consultation for this counselor: their plan's commission_percent (Free 15 · Plus 12 · Premium 10 by default). */
export async function counselorCommission(prisma: { $queryRaw: PrismaService['$queryRaw'] }, counselorId: string): Promise<number> {
  const rows = await prisma.$queryRaw<{ pct: number }[]>`SELECT olfa_counselor_commission(${counselorId}::uuid) AS pct`;
  return Number(rows[0]?.pct ?? 15);
}
