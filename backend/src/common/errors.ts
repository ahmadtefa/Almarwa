import { HttpException, HttpStatus } from '@nestjs/common';

/** Every error: what happened + how to fix it (Arabic). */
export function fail(what: string, fix: string, status = HttpStatus.BAD_REQUEST): never {
  throw new HttpException({ message: `${what} ${fix}`, what, fix }, status);
}
