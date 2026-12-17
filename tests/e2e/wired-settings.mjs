// Match Settings::initial. Fixtures override only the fields under test.
export const initialWired = Object.freeze({
  wan_mode:"Static", wan:"192.0.2.2", wan_prefix:24,
  gateway:"192.0.2.1", resolver:"192.0.2.1",
  lan:"10.42.0.1", lan_prefix:24,
  first:"10.42.0.100", last:"10.42.0.150", allow_http:true,
});
