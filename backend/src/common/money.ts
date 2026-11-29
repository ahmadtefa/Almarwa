/** Line amount in piasters. PIECE: price per unit. WEIGHT: price per kg, qty in grams (rounded to nearest piaster). */
export function lineAmount(unitType: 'PIECE' | 'WEIGHT', pricePiasters: number, qty: number): number {
  return unitType === 'WEIGHT' ? Math.round((pricePiasters * qty) / 1000) : pricePiasters * qty;
}
