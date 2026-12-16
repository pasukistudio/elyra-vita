// Sends the push messages for household points. Setup: docs/push.md.
// "Verify JWT" must be off: the function checks the x-dispatch-secret header.
import { handle } from "./handler.ts";

Deno.serve((request: Request) => handle(request, (name) => Deno.env.get(name)));
