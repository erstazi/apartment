local S = minetest.get_translator("apartment")
local furnace_fire_sounds = {}

local function can_use(pos, player)
  local name = player and player:get_player_name() or ""
  local owner = minetest.get_meta(pos):get_string("owner")
  return name ~= "" and (owner == "" or owner == name)
end

local function can_dig(pos, player)
  if not player then return false end
  local name = player:get_player_name()
  if not minetest.check_player_privs(name, {apartment_unrent = true})
      and not minetest.check_player_privs(name, {server = true}) then
    return false
  end
  local inv = minetest.get_meta(pos):get_inventory()
  return inv:is_empty("fuel") and inv:is_empty("dst") and inv:is_empty("src")
end

local function allow_put(pos, listname, index, stack, player)
  if not can_use(pos, player) then return 0 end
  local inv = minetest.get_meta(pos):get_inventory()
  if listname == "fuel" then
    if minetest.get_craft_result({method = "fuel", width = 1, items = {stack}}).time == 0 then return 0 end
    if inv:is_empty("src") then minetest.get_meta(pos):set_string("infotext", S("Furnace is empty")) end
    return stack:get_count()
  elseif listname == "src" then
    return stack:get_count()
  end
  return 0
end

local function allow_move(pos, from_list, from_index, to_list, to_index, count, player)
  local stack = minetest.get_meta(pos):get_inventory():get_stack(from_list, from_index)
  stack:set_count(count)
  return allow_put(pos, to_list, to_index, stack, player)
end

local function allow_take(pos, listname, index, stack, player)
  if not can_use(pos, player) then return 0 end
  return stack:get_count()
end

local function stop_sound(pos)
  local hash = minetest.hash_node_position(pos)
  local sounds = furnace_fire_sounds[hash]
  if sounds then
    for _, id in ipairs(sounds) do minetest.sound_fade(id, -1, 0) end
    furnace_fire_sounds[hash] = nil
  end
end

local function get_owner_infotext(meta)
  local owner = meta:get_string("owner")
  if owner ~= "" then
    return "\n"..S("Owner: @1", owner)
  end
  return ""
end

local function swap_node(pos, name)
  local node = minetest.get_node(pos)
  if node.name ~= name then
    node.name = name
    minetest.swap_node(pos, node)
  end
end

local function add_item_or_drop(inv, pos, item)
  if not item or item:is_empty() then return end
  local leftover = inv:add_item("dst", item)
  if not leftover:is_empty() then
    local drop_pos = minetest.find_node_near(pos, 1, {"air"}) or vector.offset(pos, 0, 1, 0)
    minetest.item_drop(leftover, nil, drop_pos)
  end
end

local function active_formspec(fuel_percent, item_percent)
  return "size[8,8.5]"..
    "list[context;src;2.75,0.5;1,1;]"..
    "list[context;fuel;2.75,2.5;1,1;]"..
    "image[2.75,1.5;1,1;default_furnace_fire_bg.png^[lowpart:"..fuel_percent..":default_furnace_fire_fg.png]"..
    "image[3.75,1.5;1,1;gui_furnace_arrow_bg.png^[lowpart:"..item_percent..":gui_furnace_arrow_fg.png^[transformR270]"..
    "list[context;dst;4.75,0.96;2,2;]"..
    "list[current_player;main;0,4.25;8,1;]"..
    "list[current_player;main;0,5.5;8,3;8]"..
    "listring[context;dst]listring[current_player;main]"..
    "listring[context;src]listring[current_player;main]"..
    "listring[context;fuel]listring[current_player;main]"..
    (default.get_hotbar_bg and default.get_hotbar_bg(0, 4.25) or "")
end

local function inactive_formspec()
  return "size[8,8.5]"..
    "list[context;src;2.75,0.5;1,1;]"..
    "list[context;fuel;2.75,2.5;1,1;]"..
    "image[2.75,1.5;1,1;default_furnace_fire_bg.png]"..
    "image[3.75,1.5;1,1;gui_furnace_arrow_bg.png^[transformR270]"..
    "list[context;dst;4.75,0.96;2,2;]"..
    "list[current_player;main;0,4.25;8,1;]"..
    "list[current_player;main;0,5.5;8,3;8]"..
    "listring[context;dst]listring[current_player;main]"..
    "listring[context;src]listring[current_player;main]"..
    "listring[context;fuel]listring[current_player;main]"..
    (default.get_hotbar_bg and default.get_hotbar_bg(0, 4.25) or "")
end

local function furnace_timer(pos, elapsed)
  local meta = minetest.get_meta(pos)
  local inv = meta:get_inventory()
  local fuel_time = meta:get_float("fuel_time")
  local src_time = meta:get_float("src_time")
  local fuel_totaltime = meta:get_float("fuel_totaltime")
  local timer_elapsed = meta:get_int("timer_elapsed")
  meta:set_int("timer_elapsed", timer_elapsed + 1)
  local dst_full = false
  local items_smelt = 0
  local cooked, fuel
  local update = true

  while elapsed > 0 and update do
    update = false
    local srclist = inv:get_list("src")
    local fuellist = inv:get_list("fuel")
    local aftercooked
    cooked, aftercooked = minetest.get_craft_result({method = "cooking", width = 1, items = srclist})
    local cookable = cooked.time ~= 0
    local step = math.min(elapsed, fuel_totaltime - fuel_time)
    if cookable then step = math.min(step, cooked.time - src_time) end

    if fuel_time < fuel_totaltime then
      fuel_time = fuel_time + step
      if cookable then
        src_time = src_time + step
        if src_time >= cooked.time then
          if inv:room_for_item("dst", cooked.item) then
            inv:add_item("dst", cooked.item)
            local replacement = aftercooked.items[1]
            local replacement_cook = minetest.get_craft_result({method = "cooking", width = 1, items = {replacement:to_string()}})
            if replacement:is_empty() or replacement_cook.time ~= 0 or not replacement_cook.item:is_empty() then
              inv:set_stack("src", 1, replacement)
            else
              inv:set_stack("src", 1, "")
              add_item_or_drop(inv, pos, replacement)
            end
            src_time = src_time - cooked.time
            update = true
            if cooked.replacements[1] then add_item_or_drop(inv, pos, cooked.replacements[1]) end
          else
            dst_full = true
          end
          items_smelt = items_smelt + 1
        end
      end
    else
      if cookable then
        local afterfuel
        fuel, afterfuel = minetest.get_craft_result({method = "fuel", width = 1, items = fuellist})
        if fuel.time == 0 then
          fuel_totaltime = 0
          src_time = 0
        else
          local remaining_fuel = minetest.get_craft_result({method = "fuel", width = 1, items = {afterfuel.items[1]:to_string()}})
          local replacements = fuel.replacements or {}
          if remaining_fuel.time == 0 then
            if not afterfuel.items[1]:is_empty() then replacements[#replacements + 1] = afterfuel.items[1] end
            inv:set_stack("fuel", 1, "")
          else
            inv:set_stack("fuel", 1, afterfuel.items[1])
          end
          for _, replacement in ipairs(replacements) do add_item_or_drop(inv, pos, replacement) end
          update = true
          fuel_totaltime = fuel.time + (fuel_totaltime - fuel_time)
        end
      else
        fuel_totaltime = 0
        src_time = 0
      end
      fuel_time = 0
    end
    elapsed = elapsed - step
  end

  if items_smelt > 0 then
    minetest.sound_play("default_cool_lava", {pos = pos, max_hear_distance = 16, gain = 0.07 * math.min(items_smelt, 7)}, true)
  end
  if fuel and fuel_totaltime > fuel.time then fuel_totaltime = fuel.time end
  local srclist = inv:get_list("src")
  if srclist[1]:is_empty() then src_time = 0 end

  local item_state
  local item_percent = 0
  if cooked and cooked.time ~= 0 then
    item_percent = math.floor(src_time / cooked.time * 100)
    item_state = dst_full and S("100% (output full)") or S("@1%", item_percent)
  elseif not srclist[1]:is_empty() then
    item_state = S("Not cookable")
  else
    item_state = S("Empty")
  end

  local fuel_state = S("Empty")
  local active = fuel_totaltime ~= 0
  local formspec
  if active then
    local fuel_percent = 100 - math.floor(fuel_time / fuel_totaltime * 100)
    fuel_state = S("@1%", fuel_percent)
    formspec = active_formspec(fuel_percent, item_percent)
    swap_node(pos, "apartment:furnace_active")
    if timer_elapsed == 0 or (timer_elapsed + 1) % 5 == 0 then
      local id = minetest.sound_play("default_furnace_active", {pos = pos, max_hear_distance = 16, gain = 0.25})
      local hash = minetest.hash_node_position(pos)
      furnace_fire_sounds[hash] = furnace_fire_sounds[hash] or {}
      table.insert(furnace_fire_sounds[hash], id)
      if #furnace_fire_sounds[hash] > 3 then table.remove(furnace_fire_sounds[hash], 1) end
      minetest.after(11, function()
        local sounds = furnace_fire_sounds[hash]
        if not sounds then return end
        for i = #sounds, 1, -1 do if sounds[i] == id then table.remove(sounds, i) end end
        if #sounds == 0 then furnace_fire_sounds[hash] = nil end
      end)
    end
  else
    if not inv:is_empty("fuel") then fuel_state = S("@1%", 0) end
    formspec = inactive_formspec()
    swap_node(pos, "apartment:furnace")
    minetest.get_node_timer(pos):stop()
    meta:set_int("timer_elapsed", 0)
    stop_sound(pos)
  end

  meta:set_float("fuel_totaltime", fuel_totaltime)
  meta:set_float("fuel_time", fuel_time)
  meta:set_float("src_time", src_time)
  meta:set_string("formspec", formspec)
  meta:set_string("infotext", (active and S("Furnace active") or S("Furnace inactive")).."\n"..S("(Item: @1; Fuel: @2)", item_state, fuel_state)..get_owner_infotext(meta))
  return active
end

local function get_apartment_owner(pos)
  for category, apartments in pairs(apartment.apartments or {}) do
    for descr, record in pairs(apartments) do
      if record and record.pos then
        local panel_pos = record.pos
        local panel_node = minetest.get_node(panel_pos)
        local meta = minetest.get_meta(panel_pos)

        local size_up = meta:get_int("size_up")
        local size_down = meta:get_int("size_down")
        local size_right = meta:get_int("size_right")
        local size_left = meta:get_int("size_left")
        local size_front = meta:get_int("size_front")
        local size_back = meta:get_int("size_back")

        local x1, x2 = panel_pos.x, panel_pos.x
        local y1, y2 = panel_pos.y, panel_pos.y
        local z1, z2 = panel_pos.z, panel_pos.z

        if panel_node.param2 == 0 then
          x1 = x1 - size_left
          x2 = x2 + size_right
          z1 = z1 - size_front
          z2 = z2 + size_back
        elseif panel_node.param2 == 1 then
          z1 = z1 - size_right
          z2 = z2 + size_left
          x1 = x1 - size_front
          x2 = x2 + size_back
        elseif panel_node.param2 == 2 then
          x1 = x1 - size_right
          x2 = x2 + size_left
          z1 = z1 - size_back
          z2 = z2 + size_front
        elseif panel_node.param2 == 3 then
          z1 = z1 - size_left
          z2 = z2 + size_right
          x1 = x1 - size_back
          x2 = x2 + size_front
        end

        y1 = y1 - size_down
        y2 = y2 + size_up

        if pos.x >= x1 and pos.x <= x2
            and pos.y >= y1 and pos.y <= y2
            and pos.z >= z1 and pos.z <= z2 then
          local original_owner = record.original_owner or meta:get_string("original_owner")
          local owner = record.owner or meta:get_string("owner")

          if owner == "" or owner == original_owner then
            owner = original_owner
          end

          return owner
        end
      end
    end
  end
end

local function after_place_node(pos, placer)
  local owner = get_apartment_owner(pos)
  local meta = minetest.get_meta(pos)

  if owner and owner ~= "" then
    meta:set_string("owner", owner)
    meta:set_string("doors_owner", owner)
  end

  meta:set_string("infotext", S("Furnace inactive")..get_owner_infotext(meta))
end

local function on_construct(pos)
  local meta = minetest.get_meta(pos)
  local inv = meta:get_inventory()
  inv:set_size("src", 1)
  inv:set_size("fuel", 1)
  inv:set_size("dst", 4)
  meta:set_string("formspec", inactive_formspec())
  meta:set_string("infotext", S("Furnace inactive"))
  minetest.get_node_timer(pos):start(1)
end

local function on_inventory_change(pos)
  minetest.get_node_timer(pos):start(1)
end

local function on_blast(pos)
  return {}
end

local common = {
  description = S("Apartment Furnace"),
  after_place_node = after_place_node,
  tiles = {"default_furnace_top.png^[colorize:#000000:45", "default_furnace_bottom.png^[colorize:#000000:45", "default_furnace_side.png^[colorize:#000000:45", "default_furnace_side.png^[colorize:#000000:45", "default_furnace_side.png^[colorize:#000000:45", "default_furnace_front.png^[colorize:#000000:45"},
  paramtype2 = "facedir",
  groups = {cracky = 2},
  is_ground_content = false,
  sounds = default.node_sound_stone_defaults(),
  can_dig = can_dig,
  allow_metadata_inventory_put = allow_put,
  allow_metadata_inventory_move = allow_move,
  allow_metadata_inventory_take = allow_take,
  on_blast = on_blast,
  on_metadata_inventory_move = on_inventory_change,
  on_metadata_inventory_put = on_inventory_change,
  on_metadata_inventory_take = on_inventory_change,
}

local inactive = table.copy(common)
inactive.on_construct = on_construct
inactive.on_timer = furnace_timer
minetest.register_node("apartment:furnace", inactive)

local active = table.copy(common)
active.tiles = {"default_furnace_top.png^[colorize:#000000:45", "default_furnace_bottom.png^[colorize:#000000:45", "default_furnace_side.png^[colorize:#000000:45", "default_furnace_side.png^[colorize:#000000:45", "default_furnace_side.png^[colorize:#000000:45", {name = "default_furnace_front_active.png^[colorize:#000000:45", backface_culling = false, animation = {type = "vertical_frames", aspect_w = 16, aspect_h = 16, length = 1.5}}}
active.light_source = 8
active.drop = "apartment:furnace"
active.groups = {cracky = 2, not_in_creative_inventory = 1}
active.on_timer = furnace_timer
active.on_destruct = stop_sound
minetest.register_node("apartment:furnace_active", active)


local function convert_locked_furnace(pos, node, clicker, itemstack)
  if not clicker or not clicker:is_player() then return end

  local name = clicker:get_player_name()
  local meta = minetest.get_meta(pos)

  if minetest.check_player_privs(name, {server = true})
      and itemstack:get_name() == "apartment:furnace" then

    local old_meta = meta:to_table()
    local owner = get_apartment_owner(pos)

    if not owner or owner == "" then
      owner = old_meta.fields and old_meta.fields.owner or ""
    end

    local new_node = {
      name = "apartment:furnace",
      param1 = node.param1,
      param2 = node.param2,
    }

    minetest.set_node(pos, new_node)
    meta = minetest.get_meta(pos)
    meta:from_table(old_meta)

    meta:set_string("owner", owner)
    meta:set_string("doors_owner", owner)
    meta:set_string("formspec", inactive_formspec())
    meta:set_string("infotext", S("Furnace inactive")..get_owner_infotext(meta))
    minetest.get_node_timer(pos):start(1)

    itemstack:take_item()
    clicker:set_wielded_item(itemstack)
    return
  end

  minetest.show_formspec(name,
    "nodemeta:"..pos.x..","..pos.y..","..pos.z,
    meta:get_string("formspec"))
end

minetest.register_on_mods_loaded(function()
  for _, name in ipairs({
    "locks:shared_locked_furnace",
    "locks:shared_locked_furnace_active",
  }) do
    if minetest.registered_nodes[name] then
      minetest.override_item(name, {
        on_rightclick = convert_locked_furnace,
      })
    end
  end
end)

--[[
minetest.register_craft({
  type = "shapeless",
  output = "apartment:furnace",
  recipe = {
    "default:furnace",
    "default:mese_crystal",
  },
})
]]