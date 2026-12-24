import { EventEmitter } from 'node:events';
import { slowLog, SLOW_MS } from '../src/common/slow-log';

/**
 * سطر الطلب البطيء: من غيره أي فتحة بطيئة من جهاز تاني مالهاش أثر في اللوج،
 * ومحدش يقدر يقول فين الوقت راح.
 */
function fake(method: string, url: string, ip?: string, remote?: string) {
  const req: any = { method, originalUrl: url, ip, socket: { remoteAddress: remote } };
  const res: any = new EventEmitter();
  return { req, res };
}

describe('slow request line in the log', () => {
  let log: jest.SpyInstance;
  beforeEach(() => { log = jest.spyOn(console, 'log').mockImplementation(() => {}); });
  afterEach(() => { log.mockRestore(); jest.useRealTimers(); });

  it('a request that takes more than two seconds writes one line: the path, the time and the device', () => {
    jest.useFakeTimers();
    const { req, res } = fake('GET', '/items?limit=500', '::ffff:192.168.1.44');
    slowLog(req, res, () => {});
    jest.advanceTimersByTime(SLOW_MS + 1500);
    res.emit('finish');
    expect(log).toHaveBeenCalledTimes(1);
    const line = log.mock.calls[0][0] as string;
    expect(line).toContain('/items'); // المسار
    expect(line).not.toContain('limit=500'); // من غير زوائد العنوان
    expect(line).toContain('3500'); // الوقت بالمللي ثانية
    expect(line).toContain('192.168.1.44'); // الجهاز اللي طلبه
  });

  it('a fast request writes nothing', () => {
    jest.useFakeTimers();
    const { req, res } = fake('GET', '/ping', '192.168.1.44');
    slowLog(req, res, () => {});
    jest.advanceTimersByTime(120);
    res.emit('finish');
    expect(log).not.toHaveBeenCalled();
  });

  it('the line still names the device when the address is only on the socket', () => {
    jest.useFakeTimers();
    const { req, res } = fake('POST', '/sales', undefined, '::ffff:10.0.0.7');
    slowLog(req, res, () => {});
    jest.advanceTimersByTime(SLOW_MS + 1);
    res.emit('finish');
    expect(log.mock.calls[0][0]).toContain('10.0.0.7');
  });

  it('it never touches the answer: the request goes on to its route', () => {
    const next = jest.fn();
    const { req, res } = fake('GET', '/ping', '192.168.1.44');
    slowLog(req, res, next);
    expect(next).toHaveBeenCalledTimes(1);
  });
});
