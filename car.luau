-- Written by vehicle-tools: the measurements of the model in assets/. Game units
-- (70 to a metre), x right, y forward, z up from the ground. Build the model again
-- instead of editing this file.
CAR = {
    id = "dustrunner", -- as in codemod.toml, like the prefix
    prefix = "Dust_",
    name = "Dustrunner",
    asset = "assets/rust_none_worn.gltf",
    wheels = {
        { name = "wheel_fl", x = -58.00, y = 90.00, z = 27.00, radius = 27.18 },
        { name = "wheel_fr", x = 58.00, y = 90.00, z = 27.00, radius = 27.18 },
        { name = "wheel_rl", x = -58.00, y = -88.00, z = 29.00, radius = 29.27 },
        { name = "wheel_rr", x = 58.00, y = -88.00, z = 29.00, radius = 29.27 },
    },
    hull_min = { x = -75.06, y = -131.62, z = 17.12 },
    hull_max = { x = 75.06, y = 138.20, z = 126.50 },
    steering_axis = { x = 0.0000, y = -0.8211, z = 0.5708 },
    steering = { x = -19.00, y = 27.00, z = 72.00, radius = 10.40 },
    seat = { x = -19.0, y = -5.0, z = 40.0 },
    exhausts = { { x = 21.0, y = -127.0, z = 58.0 }, { x = -21.0, y = -127.0, z = 58.0 } },
    mounts = { cage = { x = -0.0, y = -9.0, z = 139.0 }, pair = { { x = -58.6, y = 90.0, z = 94.4 }, { x = 58.6, y = 90.0, z = 94.4 } }, single = { x = -0.0, y = 86.0, z = 81.0 } },
    bay = { x = -0.0, y = -92.0, z = 70.0, width = 77.0, depth = 56.0, height = 156.0 }, -- kept free for a suit of power armor
    gunner_seat = { x = 19.0, y = -5.0, z = 40.0 },
    gunner_grips = { { x = 10.6, y = 23.6, z = 59.0 }, { x = 27.4, y = 23.6, z = 59.0 } },
}
