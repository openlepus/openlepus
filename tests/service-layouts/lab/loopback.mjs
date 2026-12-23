import { once } from "node:events";
import { createServer } from "node:net";

export async function loopbackPort() {
  const reserve = createServer().listen(0,"127.0.0.1");
  await once(reserve,"listening");
  const port = reserve.address().port;
  reserve.close();
  await once(reserve,"close");
  return port;
}
