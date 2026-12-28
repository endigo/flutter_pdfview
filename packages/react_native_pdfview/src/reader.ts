export type PdfPoint = {page: number; x: number; y: number};
export type PdfRect = readonly [number, number, number, number];
export type PdfDestination = {page?: number; target?: readonly [number, number]; uri?: string};
export type PdfLink = PdfDestination & {rect: PdfRect};
export type PdfOutline = PdfDestination & {title: string; children?: PdfOutline[]};
export type PdfError = {code: string; message: string};

export function linkAt(links: PdfLink[], {x, y}: PdfPoint) {
  for (let i = links.length - 1; i >= 0; i--) {
    const [left, top, right, bottom] = links[i].rect;
    if (x >= left && x < right && y >= top && y < bottom) return links[i];
  }
}

export function failure(code: string, message: string) {
  return Object.assign(new Error(message), {code});
}

export function validPage(page: number) {
  return Number.isSafeInteger(page) && page >= 0 && page <= 0x7fffffff;
}

type Reply = PdfError & {requestId: number; value: string};
let sequence = 0;

export class Requests {
  private callbacks = new Map<number, (reply: Reply) => void>();
  version = 0;

  read<T>(send: (id: number) => void): Promise<T> {
    return new Promise((resolve, reject) => {
      const id = ++sequence;
      this.callbacks.set(id, reply => {
        if (reply.code) reject(failure(reply.code, reply.message));
        else {
          try {
            resolve(JSON.parse(reply.value));
          } catch {
            reject(failure('internal', 'Invalid PDF response'));
          }
        }
      });
      try {
        send(id);
      } catch (error) {
        this.callbacks.delete(id);
        reject(error);
      }
    });
  }

  receive(reply: Reply) {
    this.callbacks.get(reply.requestId)?.(reply);
    this.callbacks.delete(reply.requestId);
  }

  cancel() {
    this.version++;
    for (const requestId of this.callbacks.keys()) {
      this.receive({requestId, code: 'cancelled', message: 'Document changed', value: ''});
    }
  }
}
