# Sourced by the job after RStudio Server has been started in the background.
# Wait for it to answer before the portal shows the "Connect" button.
echo "Waiting for RStudio Server to open port ${port}..."
if wait_until_port_used "${host}:${port}" 120; then
  echo "RStudio Server is listening on port ${port}."
else
  echo "Timed out waiting for RStudio Server to open port ${port}."
  pkill -P ${SCRIPT_PID}
  clean_up 1
fi
sleep 2
