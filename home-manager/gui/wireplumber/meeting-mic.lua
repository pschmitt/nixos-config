-- Feed the "Meeting Microphone" virtual source.
--
-- WirePlumber never links anything into a source, so this keeps links from
-- the denoised microphone and from soundboard clips (streams tagged with
-- meeting-mic.feed = true) to the virtual source's input ports. It reconciles
-- on every port or link change, so the graph also comes up when the
-- microphone appears after WirePlumber (boot, replug) and heals removed links.
--
-- Dictation push-to-talk (scripts/dictation-ptt.sh) sets "meeting-mic.paused"
-- on the "default" metadata while the key is held. The microphone's links are
-- then removed, so a call hears silence while dictation apps (which record
-- rnnoise_source directly) still hear the user. Soundboard clips stay linked.
-- A pause clears itself after PAUSE_LIMIT_S, so a lost key release cannot
-- leave a call silent.

local log = Log.open_topic ("s-meeting-mic")

local MIC_NODE = "meeting_source"
local FEED_NODES = { rnnoise_source = true }
-- Feeds silenced while dictation pauses the meeting mic.
local PAUSABLE_NODES = { rnnoise_source = true }
local PAUSE_KEY = "meeting-mic.paused"
local PAUSE_LIMIT_S = 600

local nodes_om = ObjectManager { Interest { type = "node" } }
local ports_om = ObjectManager { Interest { type = "port" } }
local links_om = ObjectManager { Interest { type = "link" } }
local metadata_om = ObjectManager {
  Interest {
    type = "metadata",
    Constraint { "metadata.name", "=", "default" },
  },
}

local paused = false
-- Bumped on every pause so a stale safety timeout does nothing.
local pause_generation = 0

-- Link proxies owned by this script; dropping one destroys its link.
local owned = {}

local function isFeed (node)
  local props = node.properties
  return FEED_NODES [props ["node.name"]] or props ["meeting-mic.feed"] == "true"
end

local function isPaused (node)
  return paused and PAUSABLE_NODES [node.properties ["node.name"]] == true
end

local function nodePorts (node, direction)
  local ports = {}
  for port in ports_om:iterate {
    Constraint { "node.id", "=", tostring (node ["bound-id"]) },
    Constraint { "port.direction", "=", direction },
  } do
    if direction == "in" or port.properties ["port.monitor"] ~= "true" then
      table.insert (ports, port)
    end
  end
  return ports
end

local function channelsMatch (out_port, in_port)
  local out_ch = out_port.properties ["audio.channel"]
  local in_ch = in_port.properties ["audio.channel"]
  return out_ch == in_ch or out_ch == "MONO" or in_ch == "MONO"
end

local function isLinked (out_port, in_port)
  return links_om:lookup {
    Constraint { "link.output.port", "=", tostring (out_port ["bound-id"]) },
    Constraint { "link.input.port", "=", tostring (in_port ["bound-id"]) },
  } ~= nil
end

local MAX_RETRIES = 20
local retries = 0
local retry_pending = false
local reconcile

local function scheduleRetry ()
  if retry_pending or retries >= MAX_RETRIES then
    return
  end
  retries = retries + 1
  retry_pending = true
  Core.timeout_add (250, function ()
    retry_pending = false
    reconcile ()
    return false
  end)
end

local function link (feed, out_port, mic, in_port)
  local key = out_port ["bound-id"] .. ":" .. in_port ["bound-id"]
  if owned [key] or isLinked (out_port, in_port) then
    return
  end

  log:info (string.format ("linking %s:%s -> %s:%s",
      feed.properties ["node.name"], out_port.properties ["port.name"],
      mic.properties ["node.name"], in_port.properties ["port.name"]))

  local entry = {
    feed = feed.properties ["node.name"],
    link = Link ("link-factory", {
      ["link.output.node"] = feed ["bound-id"],
      ["link.output.port"] = out_port ["bound-id"],
      ["link.input.node"] = mic ["bound-id"],
      ["link.input.port"] = in_port ["bound-id"],
    }),
  }
  owned [key] = entry
  entry.link:activate (Feature.Proxy.BOUND, function (l, e)
    if e then
      -- A new stream's ports can show up before it accepts links; retry.
      log:info ("failed to link " .. key .. ", retrying: " .. tostring (e))
      owned [key] = nil
      scheduleRetry ()
    else
      retries = 0
      entry.id = l ["bound-id"]
    end
  end)
end

function reconcile ()
  local mic = nodes_om:lookup { Constraint { "node.name", "=", MIC_NODE } }
  if not mic then
    return
  end
  local in_ports = nodePorts (mic, "in")

  for node in nodes_om:iterate () do
    if isFeed (node) and not isPaused (node) then
      for _, out_port in ipairs (nodePorts (node, "out")) do
        for _, in_port in ipairs (in_ports) do
          if channelsMatch (out_port, in_port) then
            link (node, out_port, mic, in_port)
          end
        end
      end
    end
  end
end

-- Forget links that went away (port removed, or unlinked by hand) so the next
-- reconcile can recreate them.
local function forget ()
  for key, entry in pairs (owned) do
    if entry.id and not links_om:lookup {
      Constraint { "object.id", "=", tostring (entry.id) },
    } then
      owned [key] = nil
    end
  end
end

-- Remove the links of paused feeds; reconcile recreates them on resume.
local function unlinkPaused ()
  for key, entry in pairs (owned) do
    if PAUSABLE_NODES [entry.feed] then
      log:info ("pausing " .. key)
      entry.link:request_destroy ()
      owned [key] = nil
    end
  end
end

local function setPaused (value)
  if value == paused then
    return
  end
  paused = value
  pause_generation = pause_generation + 1
  log:info (paused and "meeting mic paused" or "meeting mic resumed")

  if paused then
    unlinkPaused ()
    local generation = pause_generation
    Core.timeout_add (PAUSE_LIMIT_S * 1000, function ()
      if paused and generation == pause_generation then
        log:warning ("pause exceeded " .. PAUSE_LIMIT_S .. "s, resuming")
        local m = metadata_om:lookup ()
        if m then
          m:set (0, PAUSE_KEY, nil, nil)
        end
        setPaused (false)
      end
      return false
    end)
  else
    reconcile ()
  end
end

metadata_om:connect ("object-added", function (_, m)
  setPaused (m:find (0, PAUSE_KEY) == "true")
  m:connect ("changed", function (_, subject, key, _, value)
    if subject == 0 and (key == PAUSE_KEY or key == nil) then
      setPaused (value == "true" and key ~= nil)
    end
  end)
end)

ports_om:connect ("object-added", reconcile)
ports_om:connect ("object-removed", function ()
  forget ()
  reconcile ()
end)
links_om:connect ("object-removed", function ()
  forget ()
  reconcile ()
end)

metadata_om:activate ()
nodes_om:activate ()
links_om:activate ()
ports_om:activate ()
