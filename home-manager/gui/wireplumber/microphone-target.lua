-- Meeting Microphone is the system default, so the denoiser cannot follow it.
-- Use WirePlumber's available physical sources and ranking instead. Its default
-- node rescan also runs when a device or an audio route changes.
local nutils = require ("node-utils")
local nodes = ObjectManager { Interest { type = "node" } }
local last_target, last_filter

SimpleEventHook {
  name = "custom/select-meeting-microphone-input",
  interests = {
    EventInterest {
      Constraint { "event.type", "=", "select-default-node" },
      Constraint { "default-node.type", "=", "audio.source" },
    },
  },
  execute = function (event)
    local available = event:get_data ("available-nodes")
    local filter = nodes:lookup { Constraint { "node.name", "=", "rnnoise_source" } }
    local metadata = event:get_source ():call ("get-object-manager", "metadata")
    local filters = metadata:lookup { Constraint { "metadata.name", "=", "filters" } }
    if not available or not filter or not filters then return end

    local best, ranking
    for _, props in ipairs (available:parse ()) do
      if props ["media.class"] == "Audio/Source" and props ["device.api"] == "alsa" then
        local candidate = nutils.get_node_ranking (props)
        if not best or nutils.compare_nodes (candidate, ranking) then
          best, ranking = props ["node.name"], candidate
        end
      end
    end

    local id = filter ["bound-id"]
    if best and (best ~= last_target or id ~= last_filter) then
      filters:set (id, "filter.smart.target", "Spa:String:JSON",
          Json.Object { ["node.name"] = best }:to_string ())
      last_target, last_filter = best, id
    elseif not best then
      last_target = nil
    end
  end,
}:register ()

nodes:activate ()
