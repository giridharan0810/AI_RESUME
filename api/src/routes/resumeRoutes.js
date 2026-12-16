
import {Router} from "express"
import { parseResume } from "../controller/resumeController.js";

const router = Router();

router.post("/parse",parseResume)

export default router