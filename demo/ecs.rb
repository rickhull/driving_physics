require 'driving_physics/world'
require 'driving_physics/systems'

# let's build an engine
include DrivingPhysics
world = World.new

# create entity, add components
engine_id = world.create_entity
engine = world.add(engine_id, CombustionEngine.new)
controls = world.add(engine_id, VehicleControls.new)
gearbox = world.add(engine_id, Gearbox.new)

# add systems; order matters
world.systems = [ControlSystem.new,
                 EngineTorqueSystem.new,
                 DrivetrainSystem.new,
                 PhysicsIntegrationSystem.new]

# start the simulation
accumulator = Rational(0)
deadline = 1/10r # 0.1 seconds

while world.time < 10.0
  # how much wall time has elapsed?
  frame_time = world.sync

  # update the accumulator, with a safety cap
  accumulator += (frame_time < deadline ? frame_time : deadline)

  # drain the accumulator by running fixed-size physics steps
  while accumulator >= world.dt
    # run physics ticks
    world.update
    accumulator -= world.dt
  end

  # fake render
  sleep world.dt * 2
#  sleep world.dt * (1 + rand(4))

  # actual render: print status report
  key = :off
  key = :on if controls.key_on?
  key = :cranking if controls.key_cranking?
  
  puts format("%.2f | Key: %s | Gear: %i | Clutch: %.2f | RPM: %i",
              world.time,
              key, controls.gear, controls.clutch_pedal,
              engine.rpm)
end
